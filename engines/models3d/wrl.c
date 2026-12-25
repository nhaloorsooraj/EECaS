/*
 * wrl.c - reads VRML 2 and VRML 1 files, as far as models of parts use them: groups, transforms, materials and face sets.
 * DEF keeps the place in the text, USE reads it again.
 */
#include "mesh.h"
#include <ctype.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

#define SMOOTH 0.85        /* faces that meet flatter than this (cosine) look round */
#define MOST_NODES 200000  /* that are drawn: with USE, a short file can ask for more than any computer can do */

typedef struct { const char *at; int n; char kind; } token;      /* kind: 0 end, 'n' number, 'w' word, 's' string, or a bracket */
typedef struct { char name[64]; const char *at; } def;
typedef struct { mat m; colour c; const char *points; } state;

static const char *end;
static def *defs;
static int def_count, def_room, drawn;

static token read(const char **p)
{
	const char *s = *p;
	token t = { s, 0, 0 };
	for (;;) {
		while (s < end && (isspace((unsigned char)*s) || *s == ',')) s++;
		if (s < end && *s == '#') { while (s < end && *s != '\n') s++; continue; }
		break;
	}
	t.at = s;
	if (s >= end) { *p = s; return t; }
	if (strchr("{}[]", *s)) { t.kind = *s++; }
	else if (*s == '"') {
		t.kind = 's';
		for (s++; s < end && *s != '"'; s++) if (*s == '\\') s++;
		s++;
	} else {
		t.kind = isdigit((unsigned char)*s) || strchr("+-.", *s) ? 'n' : 'w';
		while (s < end && !isspace((unsigned char)*s) && !strchr(",{}[]\"#", *s)) s++;
	}
	if (s > end) s = end;
	t.n = (int)(s - t.at);
	*p = s;
	return t;
}
static int is(token t, const char *word) { return t.kind == 'w' && (int)strlen(word) == t.n && !strncmp(t.at, word, (size_t)t.n); }
static token peek(const char *p) { return read(&p); }

/* Behind the bracket that closes the one that was just read. */
static void leave(const char **p)
{
	for (int depth = 1; depth > 0;) {
		token t = read(p);
		if (!t.kind) return;
		if (t.kind == '{' || t.kind == '[') depth++;
		if (t.kind == '}' || t.kind == ']') depth--;
	}
}

static void skip_value(const char **p)
{
	token t = read(p);
	if (t.kind == '[' || t.kind == '{') leave(p);
	else if (t.kind == 'n') while (peek(*p).kind == 'n') read(p);
	else if (is(t, "DEF")) { read(p); skip_value(p); }
	else if (is(t, "USE")) read(p);
	else if (t.kind == 'w' && peek(*p).kind == '{') { read(p); leave(p); }
}

/* The value of a field in the node whose body starts here, NULL without one. */
static const char *field(const char *p, const char *name)
{
	for (;;) {
		token t = read(&p);
		if (!t.kind || t.kind == '}') return NULL;
		if (is(t, name)) return p;
		if (is(t, "DEF")) { read(&p); continue; }
		if (t.kind == '{') { leave(&p); continue; }
		if (t.kind == 'w' && peek(p).kind != '{' && peek(p).kind != '}') skip_value(&p);
	}
}

static int numbers(const char *p, double *out, int n)
{
	int k = 0;
	if (p) while (k < n && peek(p).kind == 'n') out[k++] = strtod(read(&p).at, NULL);
	return k;
}
static double *list(const char *p, int *n)
{
	double *out = NULL;
	int room = 0;
	*n = 0;
	if (!p) return NULL;
	if (peek(p).kind == '[') read(&p);
	while (peek(p).kind == 'n') {
		out = grow(out, &room, *n + 1, sizeof *out);
		out[(*n)++] = strtod(read(&p).at, NULL);
	}
	return out;
}

/* The body of the node that is written here or that USE names, and its type. What USE names is no USE itself: that could go round for ever. */
static const char *body_of(const char *p, token *type, int used)
{
	if (!p) return NULL;
	*type = read(&p);
	if (is(*type, "DEF")) {
		token name = read(&p);
		defs = grow(defs, &def_room, def_count + 1, sizeof *defs);
		int n = name.n < 63 ? name.n : 63;
		memcpy(defs[def_count].name, name.at, (size_t)n);
		defs[def_count].name[n] = 0;
		defs[def_count++].at = p;
		*type = read(&p);
	}
	if (is(*type, "USE")) {
		if (used) return NULL;
		token name = read(&p);
		for (int k = def_count - 1; k >= 0; k--)
			if ((int)strlen(defs[k].name) == name.n && !strncmp(defs[k].name, name.at, (size_t)name.n)) return body_of(defs[k].at, type, 1);
		return NULL;
	}
	return type->kind == 'w' && read(&p).kind == '{' ? p : NULL;
}
static const char *body(const char *p, token *type) { return body_of(p, type, 0); }

static mat turning(const double r[4])
{
	vec3 a = unit(v3(r[0], r[1], r[2]));
	double c = cos(r[3]), s = sin(r[3]), t = 1 - c;
	mat m = { { t * a.x * a.x + c, t * a.x * a.y - s * a.z, t * a.x * a.z + s * a.y, 0,
		t * a.x * a.y + s * a.z, t * a.y * a.y + c, t * a.y * a.z - s * a.x, 0,
		t * a.x * a.z - s * a.y, t * a.y * a.z + s * a.x, t * a.z * a.z + c, 0 } };
	return m;
}

static mat transform(const char *p)
{
	double by[3] = { 0, 0, 0 }, r[4] = { 0, 0, 1, 0 }, s[3] = { 1, 1, 1 }, about[3] = { 0, 0, 0 };
	numbers(field(p, "translation"), by, 3);
	numbers(field(p, "rotation"), r, 4);
	if (!numbers(field(p, "scale"), s, 3)) numbers(field(p, "scaleFactor"), s, 3);
	numbers(field(p, "center"), about, 3);
	mat move = identity(), size = identity(), back = identity();
	for (int k = 0; k < 3; k++) {
		move.m[k * 4 + 3] = by[k] + about[k];
		size.m[k * 5] = s[k];
		back.m[k * 4 + 3] = -about[k];
	}
	return times(times(move, turning(r)), times(size, back));
}

static void material(const char *p, colour *c)
{
	double d[3], see = 0;
	const char *at = field(p, "diffuseColor");
	if (at && peek(at).kind == '[') read(&at);
	if (numbers(at, d, 3) == 3) { c->r = (float)d[0]; c->g = (float)d[1]; c->b = (float)d[2]; }
	at = field(p, "transparency");
	if (at && peek(at).kind == '[') read(&at);
	if (numbers(at, &see, 1)) c->a = (float)(1 - see);
}

static void faces(const char *p, state *s)
{
	int n, count;
	token type;
	const char *points = body(field(p, "coord"), &type);
	double *at = list(points ? field(points, "point") : s->points, &n), *index = list(field(p, "coordIndex"), &count);
	n /= 3;
	double crease = 0;
	double smooth = numbers(field(p, "creaseAngle"), &crease, 1) ? cos(crease) : SMOOTH;
	const char *ccw = field(p, "ccw");
	int turned = ccw && is(peek(ccw), "FALSE");
	vec3 *put_at = malloc((size_t)(n + 1) * sizeof *put_at), *normal = NULL;
	for (int k = 0; k < n; k++) put_at[k] = put(s->m, v3(at[k * 3], at[k * 3 + 1], at[k * 3 + 2]));
	/* First the triangles, then the normals from all faces that meet in a corner. */
	int *corners = NULL, corner_count = 0, room = 0, normal_room = 0, *ring = NULL, ring_room = 0;
	for (int from = 0; from < count;) {
		int m = 0, bad = 0;
		while (from + m < count && index[from + m] >= 0) m++;
		ring = grow(ring, &ring_room, m * 5 + 5, sizeof *ring);
		int *out = ring + m;
		for (int k = 0; k < m; k++) { ring[k] = k; bad |= index[from + k] >= n; }
		if (m >= 3 && !bad) {
			#define P(k) put_at[(int)index[from + (k)]]
			vec3 up = v3(0, 0, 0);
			for (int k = 1; k + 1 < m; k++) up = add(up, cross(sub(P(k), P(0)), sub(P(k + 1), P(0))));
			up = unit(up);
			int got = 1;
			if (m == 3) for (int k = 0; k < 3; k++) out[k] = k;
			else {
				vec3 x = unit(fabs(up.x) < 0.8 ? cross(up, v3(1, 0, 0)) : cross(up, v3(0, 1, 0))), y = cross(up, x);
				vec2 *flat = malloc((size_t)m * sizeof *flat);
				for (int k = 0; k < m; k++) { flat[k].x = dot(P(k), x); flat[k].y = dot(P(k), y); }
				got = cut_polygon(flat, ring, m, out, NULL, NULL);
				free(flat);
			}
			corners = grow(corners, &room, corner_count + got * 3, sizeof *corners);
			normal = grow(normal, &normal_room, corner_count + got * 3, sizeof *normal);
			for (int k = 0; k < got * 3; k++) { normal[corner_count] = turned ? mul(up, -1) : up; corners[corner_count++] = (int)index[from + out[k]]; }
		}
		from += m + 1;
	}
	int *first = malloc((size_t)(n + 1) * sizeof(int)), *more = malloc((size_t)(corner_count + 1) * sizeof(int));
	for (int k = 0; k < n; k++) first[k] = -1;
	for (int k = 0; k < corner_count; k++) { more[k] = first[corners[k]]; first[corners[k]] = k; }
	for (int k = 0; k + 2 < corner_count; k += 3) {
		vec3 a[3], b[3];
		for (int j = 0; j < 3; j++) {
			int to = turned ? 2 - j : j;
			vec3 sum = v3(0, 0, 0);
			for (int i = first[corners[k + j]]; i >= 0; i = more[i]) if (dot(normal[i], normal[k + j]) >= smooth) sum = add(sum, normal[i]);
			a[to] = put_at[corners[k + j]];
			b[to] = unit(sum);
		}
		mesh_triangle(s->c, a, b);
	}
	free(at); free(index); free(put_at); free(normal); free(corners); free(ring); free(first); free(more);
}

static void node(const char *p, state *s, int depth);

static void nodes(const char *p, state *s, int depth)
{
	if (!p) return;
	if (peek(p).kind != '[') { node(p, s, depth); return; }
	read(&p);
	while (peek(p).kind == 'w') {
		node(p, s, depth);
		skip_value(&p);
	}
}

/* VRML 1 has its nodes in a row, and each changes what comes behind it. */
static void row(const char *p, state *s, int depth)
{
	for (;;) {
		token t = peek(p);
		if (!t.kind || t.kind == '}') return;
		const char *at = p;
		token type;
		if (t.kind != 'w') { skip_value(&p); continue; }
		if (is(t, "DEF") || is(t, "USE")) { node(at, s, depth); skip_value(&p); continue; }
		read(&p);
		if (peek(p).kind == '{') {
			p = at;
			if (body(p, &type)) node(at, s, depth);
		}
		skip_value(&p);
	}
}

static void node(const char *p, state *s, int depth)
{
	token t;
	const char *in = body(p, &t);
	if (!in || depth > 60 || ++drawn > MOST_NODES) return;
	state here = *s;
	if (is(t, "Transform") && (field(in, "children") || !field(in, "scaleFactor"))) {
		if (field(in, "children")) {
			here.m = times(s->m, transform(in));
			nodes(field(in, "children"), &here, depth + 1);
		} else s->m = times(s->m, transform(in));
	}
	else if (is(t, "Transform") || is(t, "Translation") || is(t, "Rotation") || is(t, "Scale")) s->m = times(s->m, transform(in));
	else if (is(t, "Group") || is(t, "Anchor") || is(t, "Collision") || is(t, "Billboard")) {
		if (field(in, "children")) nodes(field(in, "children"), &here, depth + 1);
		else row(in, s, depth + 1);
	}
	else if (is(t, "Switch")) nodes(field(in, "choice"), &here, depth + 1);
	else if (is(t, "Separator") || is(t, "TransformSeparator")) row(in, &here, depth + 1);
	else if (is(t, "Material")) material(in, &s->c);
	else if (is(t, "Coordinate3")) s->points = field(in, "point");
	else if (is(t, "Shape")) {
		token kind;
		const char *look = body(field(in, "appearance"), &kind);
		const char *of = look ? body(field(look, "material"), &kind) : NULL;
		if (of) material(of, &here.c);
		nodes(field(in, "geometry"), &here, depth + 1);
	}
	else if (is(t, "IndexedFaceSet")) faces(in, s);
}

int read_wrl(const char *text, size_t size)
{
	end = text + size;
	if (strncmp(text, "#VRML", 5)) return 0;
	state s = { identity(), { 0.8f, 0.8f, 0.8f, 1 }, NULL };
	const char *p = text;
	while (peek(p).kind == 'w') {
		node(p, &s, 0);
		skip_value(&p);
	}
	return mesh_count() > 0;
}
