/* mesh.c - triangles in groups of one colour, and the cutting of polygons. */
#include "mesh.h"
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

double length(vec3 a) { return sqrt(dot(a, a)); }
vec3 unit(vec3 a) { double l = length(a); return l > 0 ? mul(a, 1 / l) : v3(0, 0, 1); }

mat identity(void) { mat a = { { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0 } }; return a; }
mat times(mat a, mat b)
{
	mat o;
	for (int r = 0; r < 3; r++)
		for (int c = 0; c < 4; c++) {
			o.m[r * 4 + c] = c == 3 ? a.m[r * 4 + 3] : 0;
			for (int k = 0; k < 3; k++) o.m[r * 4 + c] += a.m[r * 4 + k] * b.m[k * 4 + c];
		}
	return o;
}
vec3 turn(mat a, vec3 p)
{
	return v3(a.m[0] * p.x + a.m[1] * p.y + a.m[2] * p.z, a.m[4] * p.x + a.m[5] * p.y + a.m[6] * p.z, a.m[8] * p.x + a.m[9] * p.y + a.m[10] * p.z);
}
vec3 put(mat a, vec3 p) { return add(turn(a, p), v3(a.m[3], a.m[7], a.m[11])); }
mat inverse_rigid(mat a)
{
	mat o = { { a.m[0], a.m[4], a.m[8], 0, a.m[1], a.m[5], a.m[9], 0, a.m[2], a.m[6], a.m[10], 0 } };
	vec3 t = turn(o, v3(a.m[3], a.m[7], a.m[11]));
	o.m[3] = -t.x; o.m[7] = -t.y; o.m[11] = -t.z;
	return o;
}

void *grow(void *list, int *room, int need, size_t size)
{
	if (need <= *room) return list;
	int to = *room ? *room * 2 : 64;
	while (to < need) to *= 2;
	list = realloc(list, (size_t)to * size);
	if (!list) { fprintf(stderr, "out of memory\n"); exit(2); }
	*room = to;
	return list;
}

/* ---- Triangles ---- */
typedef struct { colour c; float *at, *normal; int n, room, room2; } group;
static group *groups;
static int group_count, group_room;

void mesh_triangle(colour c, const vec3 p[3], const vec3 n[3])
{
	int g = group_count - 1;
	while (g >= 0 && memcmp(&groups[g].c, &c, sizeof c)) g--;
	if (g < 0) {
		groups = grow(groups, &group_room, group_count + 1, sizeof *groups);
		g = group_count++;
		memset(&groups[g], 0, sizeof *groups);
		groups[g].c = c;
	}
	group *to = &groups[g];
	to->at = grow(to->at, &to->room, to->n + 9, sizeof(float));
	to->normal = grow(to->normal, &to->room2, to->n + 9, sizeof(float));
	for (int k = 0; k < 3; k++) {
		float *a = to->at + to->n, *b = to->normal + to->n;
		a[0] = (float)p[k].x; a[1] = (float)p[k].y; a[2] = (float)p[k].z;
		b[0] = (float)n[k].x; b[1] = (float)n[k].y; b[2] = (float)n[k].z;
		to->n += 3;
	}
}

int mesh_count(void)
{
	int n = 0;
	for (int g = 0; g < group_count; g++) n += groups[g].n / 9;
	return n;
}

/* "MSH1", groups; of each: r g b a, corners, their places, their normals. Little endian, as every computer of today. */
int mesh_write(const char *path, double scale)
{
	FILE *f = fopen(path, "wb");
	if (!f) return 0;
	int32_t count = group_count;
	fwrite("MSH1", 1, 4, f);
	fwrite(&count, 4, 1, f);
	for (int g = 0; g < group_count; g++) {
		int32_t corners = groups[g].n / 3;
		for (int k = 0; k < groups[g].n; k++) groups[g].at[k] *= (float)scale;
		fwrite(&groups[g].c, 4, 4, f);
		fwrite(&corners, 4, 1, f);
		fwrite(groups[g].at, 4, (size_t)groups[g].n, f);
		fwrite(groups[g].normal, 4, (size_t)groups[g].n, f);
	}
	return !fclose(f);
}

/* ---- Polygons: the best ear goes first ---- */
static double side(vec2 a, vec2 b, vec2 c) { return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x); }

static int is_ear(const vec2 *at, const int *ring, const int *next, const int *prev, int i, double least)
{
	vec2 a = at[ring[prev[i]]], b = at[ring[i]], c = at[ring[next[i]]];
	if (side(a, b, c) <= least) return 0;
	for (int k = next[next[i]]; k != prev[i]; k = next[k]) {
		vec2 p = at[ring[k]];
		/* Corners that lie on one of these three are where a hole was joined. */
		if ((p.x == a.x && p.y == a.y) || (p.x == b.x && p.y == b.y) || (p.x == c.x && p.y == c.y)) continue;
		if (side(a, b, p) >= 0 && side(b, c, p) >= 0 && side(c, a, p) >= 0) return 0;
	}
	return 1;
}

int cut_polygon(const vec2 *at, const int *ring, int n, int *out, cut_cost cost, void *with)
{
	if (n < 3) return 0;
	int *next = malloc((size_t)n * 2 * sizeof(int)), *prev = next + n;
	double *price = malloc((size_t)n * sizeof(double));      /* of the cut that takes this corner off, -1 not possible */
	double area = 0;
	for (int i = 0; i < n; i++) {
		next[i] = (i + 1) % n;
		prev[i] = (i + n - 1) % n;
		vec2 a = at[ring[i]], b = at[ring[next[i]]];
		area += a.x * b.y - b.x * a.y;
	}
	double least = fabs(area) * 1e-9;
	int count = 0, left = n, start = 0, again = 1;
	#define PRICE(i) do { \
		vec2 pa = at[ring[prev[i]]], pc = at[ring[next[i]]]; \
		price[i] = !is_ear(at, ring, next, prev, i, least) ? -1 : cost ? cost(with, ring[prev[i]], ring[next[i]]) : hypot(pa.x - pc.x, pa.y - pc.y); } while (0)
	while (left > 3) {
		int best = -1, i = start;
		if (again) for (int k = 0; k < left; k++, i = next[i]) PRICE(i);
		for (int k = 0; k < left; k++, i = next[i]) if (price[i] >= 0 && (best < 0 || price[i] < price[best])) best = i;
		if (best < 0) {
			if (!again) { again = 1; continue; }
			if (least > 0) { least = 0; continue; }
			/* Only flat or crossing corners are left: take the flattest off without a triangle. */
			double flat = 1e300;
			best = start;      /* also when nothing can be compared, because a point is not a number */
			for (int k = 0; k < left; k++, i = next[i]) {
				double s = fabs(side(at[ring[prev[i]]], at[ring[i]], at[ring[next[i]]]));
				if (s < flat) { flat = s; best = i; }
			}
			if (flat > fabs(area) * 1e-6) { out[count * 3] = ring[prev[best]]; out[count * 3 + 1] = ring[best]; out[count * 3 + 2] = ring[next[best]]; count++; }
		} else {
			out[count * 3] = ring[prev[best]];
			out[count * 3 + 1] = ring[best];
			out[count * 3 + 2] = ring[next[best]];
			count++;
		}
		again = 0;
		int p = prev[best], q = next[best];
		next[p] = q;
		prev[q] = p;
		start = q;
		left--;
		PRICE(p);
		PRICE(q);
	}
	out[count * 3] = ring[prev[start]];
	out[count * 3 + 1] = ring[start];
	out[count * 3 + 2] = ring[next[start]];
	count++;
	free(next);
	free(price);
	return count;
}
