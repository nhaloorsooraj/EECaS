/*
 * iges.c - writes the faces of a STEP file as an IGES 5.3 file: trimmed surfaces (144), with the exact lines, arcs and splines around them.
 *
 * Each face has its surface, and for each bound a curve on the surface (142) that is given twice: in u and v, and in space.
 */
#include "faces.h"
#include <math.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

/* === CONTROL KNOBS === */
#define DATA_WIDE 64       /* columns for parameters, fixed by the standard */
#define SAMPLES 16         /* lines for an edge that has no curve in the file, on a round surface */
#define MARGIN 0.01        /* mm that the plane under a flat face is wider than it */

typedef struct { char *text; int n, room; } words;
typedef struct { int type, form, matrix, colour, parts, first, lines; } entry;

static int is_open, faces;
static entry *entries;
static int entry_n, entry_room;
static words data;          /* the finished lines of the parameter section */
static int data_lines;
static words now;           /* parameters of the entry that is being written */
static struct { colour c; int id; } *known;
static int known_n, known_room;
static int *shell, shell_n, shell_room;

void iges_start(void) { is_open = 1; }
int iges_open(void) { return is_open; }

static void put_text(words *w, const char *text, int n)
{
	w->text = grow(w->text, &w->room, w->n + n + 1, 1);
	memcpy(w->text + w->n, text, (size_t)n);
	w->n += n;
	w->text[w->n] = 0;
}
static void put_int(int v) { char t[24]; put_text(&now, t, snprintf(t, sizeof t, ",%d", v)); }
static void put_real(double v)
{
	char t[40];
	if (fabs(v) < 1e-12) v = 0;
	int n = snprintf(t, sizeof t, ",%.11G", v);
	if (!strpbrk(t, ".E")) { t[n++] = '.'; t[n] = 0; }
	else if (!strchr(t, '.')) {      /* 1E-05 is no number there, 1.E-05 is */
		char *e = strchr(t, 'E');
		memmove(e + 1, e, strlen(e) + 1);
		*e = '.';
		n++;
	}
	put_text(&now, t, n);
}
static void put_point(vec3 p) { put_real(p.x); put_real(p.y); put_real(p.z); }

/* Ends the entry whose parameters were put. Gives its number, that of its first line in the directory. */
static int entity(int type, int form, int matrix, int color, int parts)
{
	entries = grow(entries, &entry_room, entry_n + 1, sizeof *entries);
	int id = entry_n * 2 + 1;
	entry *e = &entries[entry_n++];
	*e = (entry){ type, form, matrix, color, parts, data_lines + 1, 0 };
	char head[16];
	words all = { 0 };
	put_text(&all, head, snprintf(head, sizeof head, "%d", type));
	put_text(&all, now.text ? now.text : "", now.n);
	put_text(&all, ";", 1);
	now.n = 0;
	for (int at = 0; at < all.n;) {
		int n = all.n - at;
		if (n > DATA_WIDE) for (n = DATA_WIDE; n > 1 && all.text[at + n - 1] != ','; n--);
		char line[96];
		put_text(&data, line, snprintf(line, sizeof line, "%-64.*s %7dP%7d\n", n, all.text + at, id, ++data_lines));
		e->lines++;
		at += n;
	}
	free(all.text);
	return id;
}

static int colour_entity(colour c)
{
	for (int k = 0; k < known_n; k++) if (known[k].c.r == c.r && known[k].c.g == c.g && known[k].c.b == c.b) return known[k].id;
	put_real(c.r * 100); put_real(c.g * 100); put_real(c.b * 100);
	int id = entity(314, 0, 0, 0, 200);
	known = grow(known, &known_room, known_n + 1, sizeof *known);
	known[known_n].c = c;
	known[known_n++].id = id;
	return id;
}

/* ---- Curves. All are parts of something else: 10000, or 10500 in u and v ---- */
static double size_of(mat m) { return length(turn(m, v3(1, 0, 0))); }

static int line_entity(vec3 a, vec3 b) { put_point(a); put_point(b); return entity(110, 0, 0, 0, 10000); }

static int spline_entity(int degree, int n, const double *knots, const vec3 *points, const double *weight, double from, double to, int parts)
{
	vec3 a = points[0], b = points[n - 1];
	put_int(n - 1); put_int(degree);
	put_int(parts == 10500); put_int(length(sub(a, b)) < 1e-6); put_int(!weight); put_int(0);
	for (int k = 0; k < n + degree + 1; k++) put_real(knots[k]);
	for (int k = 0; k < n; k++) put_real(weight ? weight[k] : 1);
	for (int k = 0; k < n; k++) put_point(points[k]);
	put_real(from); put_real(to);
	put_point(v3(0, 0, parts == 10500));
	return entity(126, 0, 0, 0, parts);
}

static int polyline_entity(const vec3 *points, int n, int parts)
{
	double *knots = malloc((size_t)(n + 2) * sizeof *knots);
	knots[0] = 0;
	knots[n + 1] = n - 1;
	for (int k = 0; k < n; k++) knots[k + 1] = k;
	int id = spline_entity(1, n, knots, points, NULL, 0, n - 1, parts);
	free(knots);
	return id;
}

/* A circle in the XY plane of `at`, from an angle over so many radians. It starts at its own angle 0, so that nothing depends on whole turns. */
static int arc_entity(mat at, double r, double from, double by)
{
	double s = size_of(at);
	mat m = at;
	double c = cos(from), n = sin(from), way = by < 0 ? -1 : 1;
	for (int k = 0; k < 3; k++) {
		double x = at.m[k * 4] / s, y = at.m[k * 4 + 1] / s, z = at.m[k * 4 + 2] / s;
		m.m[k * 4] = x * c + y * n;
		m.m[k * 4 + 1] = (y * c - x * n) * way;
		m.m[k * 4 + 2] = z * way;
	}
	for (int k = 0; k < 12; k++) put_real(m.m[k]);
	int matrix = entity(124, 0, 0, 0, 10000);
	by = fabs(by);
	int full = by > 2 * M_PI - 1e-7;
	put_real(0); put_real(0); put_real(0); put_real(r * s); put_real(0);
	put_real(full ? r * s : r * s * cos(by)); put_real(full ? 0 : r * s * sin(by));
	return entity(100, 0, matrix, 0, 10000);
}

/* The part of a curve that these points lie on, in their direction. */
static int edge_entity(const curve *c, const vec3 *in, int n, mat place, double tolerance)
{
	vec3 a = put(place, in[0]), b = put(place, in[n - 1]);
	if (c && c->kind == 'l') return line_entity(a, b);
	if (c && c->kind == 'c' && fabs(c->a - c->b) < 1e-9 * c->a) {
		double from = curve_place(c, in[0]), t = from;
		for (int k = 1; k < n; k++) {
			double next = curve_place(c, in[k]);
			t = next + round((t - next) / (2 * M_PI)) * 2 * M_PI;
		}
		if (fabs(t - from) > 1e-9) return arc_entity(times(place, c->at), c->a, from, t - from);
	}
	if (c && c->kind == 's' && n > 1) {
		int m = c->t.n, p = c->t.degree, closed = length(sub(in[0], in[n - 1])) < tolerance * 1e-3;
		double lo = curve_from(c), hi = curve_to(c), from = curve_place(c, in[0]), to = curve_place(c, in[n - 1]), mid = curve_place(c, in[n / 2]);
		int ends_meet = length(sub(on_curve(c, lo), on_curve(c, hi))) < tolerance * 0.1;
		if (ends_meet) {      /* the same place is at both ends */
			int up = n > 2 ? curve_place(c, in[1]) < curve_place(c, in[n - 2]) : from < to;
			if (fabs(from - lo) < (hi - lo) * 1e-6 || fabs(from - hi) < (hi - lo) * 1e-6) from = up ? lo : hi;
			if (fabs(to - lo) < (hi - lo) * 1e-6 || fabs(to - hi) < (hi - lo) * 1e-6) to = up ? hi : lo;
		}
		int right = n < 3 ? !closed : (from < mid && mid < to) || (from > mid && mid > to);
		if (right && fabs(to - from) > (hi - lo) * 1e-9) {
			int back = to < from, total = m + p + 1;
			vec3 *points = malloc((size_t)m * sizeof *points);
			double *weight = c->weight ? malloc((size_t)m * sizeof *weight) : NULL, *knots = malloc((size_t)total * sizeof *knots);
			for (int k = 0; k < m; k++) {
				points[k] = put(place, c->points[back ? m - 1 - k : k]);
				if (weight) weight[k] = c->weight[back ? m - 1 - k : k];
			}
			for (int k = 0; k < total; k++) knots[k] = back ? lo + hi - c->t.knots[total - 1 - k] : c->t.knots[k];
			int id = spline_entity(p, m, knots, points, weight, back ? lo + hi - from : from, back ? lo + hi - to : to, 10000);
			free(points); free(weight); free(knots);
			return id;
		}
	}
	if (n == 2) return line_entity(a, b);
	vec3 *points = malloc((size_t)n * sizeof *points);
	for (int k = 0; k < n; k++) points[k] = put(place, in[k]);
	int id = polyline_entity(points, n, 10000);
	free(points);
	return id;
}

/* ---- Surfaces ---- */
/* How u and v of a face become the two numbers of its IGES surface. */
typedef struct { int turned, none; double from, by, round; } way;

static int plane_entity(const surface *s, mat place, vec2 lo, vec2 hi)
{
	double more = MARGIN / size_of(place);
	lo.x -= more; lo.y -= more; hi.x += more; hi.y += more;
	const int head[] = { 1, 1, 1, 1, 0, 0, 1, 0, 0 };
	for (int k = 0; k < 9; k++) put_int(head[k]);
	put_real(lo.x); put_real(lo.x); put_real(hi.x); put_real(hi.x);
	put_real(lo.y); put_real(lo.y); put_real(hi.y); put_real(hi.y);
	for (int k = 0; k < 4; k++) put_real(1);
	for (int k = 0; k < 4; k++) { vec2 p = { k & 1 ? hi.x : lo.x, k & 2 ? hi.y : lo.y }; put_point(put(place, on_surface(s, p))); }
	put_real(lo.x); put_real(hi.x); put_real(lo.y); put_real(hi.y);
	return entity(128, 0, 0, 0, 10000);
}

static int points_entity(const surface *s, mat place)
{
	const basis *u = &s->u, *v = &s->v;
	put_int(u->n - 1); put_int(v->n - 1); put_int(u->degree); put_int(v->degree);
	put_int(s->around[0] > 0); put_int(s->around[1] > 0); put_int(!s->weight); put_int(0); put_int(0);
	for (int k = 0; k < u->n + u->degree + 1; k++) put_real(u->knots[k]);
	for (int k = 0; k < v->n + v->degree + 1; k++) put_real(v->knots[k]);
	for (int j = 0; j < v->n; j++) for (int i = 0; i < u->n; i++) put_real(s->weight ? s->weight[i * v->n + j] : 1);
	for (int j = 0; j < v->n; j++) for (int i = 0; i < u->n; i++) put_point(put(place, s->points[i * v->n + j]));
	put_real(u->knots[u->degree]); put_real(u->knots[u->n]); put_real(v->knots[v->degree]); put_real(v->knots[v->n]);
	return entity(128, 0, 0, 0, 10000);
}

static int surface_entity(const surface *s, mat place, vec2 lo, vec2 hi, way *w)
{
	mat at = times(place, s->at);
	*w = (way){ 0, 0, 0, 1, 0 };
	if (s->kind == 'p') return plane_entity(s, place, lo, hi);
	if (s->kind == 's') {
		double eu = (s->u.knots[s->u.n] - s->u.knots[s->u.degree]) * 1e-6, ev = (s->v.knots[s->v.n] - s->v.knots[s->v.degree]) * 1e-6;
		w->none = lo.x < s->u.knots[s->u.degree] - eu || hi.x > s->u.knots[s->u.n] + eu || lo.y < s->v.knots[s->v.degree] - ev || hi.y > s->v.knots[s->v.n] + ev;
		return points_entity(s, place);
	}
	if (s->kind == 'e') {
		/* The start of the directrix, moved to the end of the way. The ways along a circle or a spline are counted differently there. */
		w->none = 1;
		vec2 p = { lo.x, lo.y }, q = { lo.x, hi.y };
		mat moved = place;
		vec3 by = turn(place, mul(s->along, lo.y));
		moved.m[3] += by.x; moved.m[7] += by.y; moved.m[11] += by.z;
		int c;
		if (s->c->kind == 'l') { vec2 r = { hi.x, lo.y }; c = line_entity(put(place, on_surface(s, p)), put(place, on_surface(s, r))); }
		else if (s->c->kind == 'c' && s->c->a == s->c->b) c = arc_entity(times(moved, s->c->at), s->c->a, lo.x, fmin(hi.x - lo.x, 2 * M_PI));
		else {
			enum { MANY = 129 };
			vec3 points[MANY];
			for (int k = 0; k < MANY; k++) points[k] = put(moved, on_curve(s->c, s->c->kind == 's' ? curve_from(s->c) + (curve_to(s->c) - curve_from(s->c)) * k / (MANY - 1) : lo.x + (hi.x - lo.x) * k / (MANY - 1)));
			if (s->c->kind == 's') {
				for (int k = 0; k < s->c->t.n && k < MANY; k++) points[k] = put(moved, s->c->points[k]);
				if (s->c->t.n <= MANY) c = spline_entity(s->c->t.degree, s->c->t.n, s->c->t.knots, points, s->c->weight, curve_from(s->c), curve_to(s->c), 10000);
				else c = polyline_entity(points, MANY, 10000);
				p.x = q.x = curve_from(s->c);
			} else c = polyline_entity(points, MANY, 10000);
		}
		put_int(c);
		put_point(put(place, on_surface(s, q)));
		return entity(122, 0, 0, 0, 10000);
	}
	/* All others are something turned around the Z axis. */
	w->turned = 1;
	w->from = lo.y;
	int profile;
	mat side = at;      /* X outwards, Y along the axis */
	for (int k = 0; k < 3; k++) { side.m[k * 4 + 1] = at.m[k * 4 + 2]; side.m[k * 4 + 2] = -at.m[k * 4 + 1]; }
	if (s->kind == 'b') profile = arc_entity(side, s->r, lo.y, fmin(hi.y - lo.y, M_PI));
	else if (s->kind == 't') {
		vec3 middle = put(at, v3(s->r, 0, 0));
		side.m[3] = middle.x; side.m[7] = middle.y; side.m[11] = middle.z;
		profile = arc_entity(side, s->r2, lo.y, fmin(hi.y - lo.y, 2 * M_PI));
	} else if (s->kind == 'r' && s->c->kind == 'c' && s->c->a == s->c->b) profile = arc_entity(times(place, s->c->at), s->c->a, lo.y, fmin(hi.y - lo.y, 2 * M_PI));
	else if (s->kind == 'r' && s->c->kind == 's') {
		vec3 *points = malloc((size_t)s->c->t.n * sizeof *points);
		for (int k = 0; k < s->c->t.n; k++) points[k] = put(place, s->c->points[k]);
		profile = spline_entity(s->c->t.degree, s->c->t.n, s->c->t.knots, points, s->c->weight, curve_from(s->c), curve_to(s->c), 10000);
		free(points);
		w->from = 0;
	} else {
		vec2 p = { 0, lo.y }, q = { 0, hi.y };
		if (s->kind == 'r' && s->c->kind == 'c') {
			vec3 points[SAMPLES * 4 + 1];
			for (int k = 0; k <= SAMPLES * 4; k++) { p.y = lo.y + (hi.y - lo.y) * k / (SAMPLES * 4); points[k] = put(place, on_surface(s, p)); }
			profile = polyline_entity(points, SAMPLES * 4 + 1, 10000);
			w->none = 1;
		} else {
			profile = line_entity(put(place, on_surface(s, p)), put(place, on_surface(s, q)));
			w->by = 1 / fmax(hi.y - lo.y, 1e-300);
		}
	}
	int axis = line_entity(put(at, v3(0, 0, 0)), put(at, v3(0, 0, 1 / size_of(at))));
	put_int(axis); put_int(profile);
	/* Some programs lose their way with angles below 0. */
	w->round = -floor((lo.x + 1e-9) / (2 * M_PI)) * 2 * M_PI;
	put_real(lo.x + w->round); put_real(fmin(hi.x, lo.x + 2 * M_PI) + w->round);
	return entity(120, 0, 0, 0, 10000);
}

/* ---- Faces ---- */
static int joined(const int *list, int n, int parts)
{
	if (n == 1) return list[0];
	put_int(n);
	for (int k = 0; k < n; k++) put_int(list[k]);
	return entity(102, 0, 0, 0, parts);
}

static int bound_entity(const surface *s, const loop *given, int hole, int on, const way *w, const curve *const *used, mat place, double tolerance)
{
	int n = given->n, start = 0, a = 0, b = 0;
	/* Around a face counter-clockwise, around a hole the other way. On a turned surface this is meant with the angle to the right. */
	loop turned = *given;
	const loop *l = given;
	if ((given->area > 0) == hole) {
		turned.at = malloc((size_t)n * sizeof *turned.at);
		turned.in = malloc((size_t)n * sizeof *turned.in);
		turned.by = malloc((size_t)n * sizeof *turned.by);
		for (int k = 0; k < n; k++) { turned.at[k] = given->at[n - 1 - k]; turned.in[k] = given->in[n - 1 - k]; turned.by[k] = given->by[(2 * n - 2 - k) % n]; }
		l = &turned;
	}
	int *flat = malloc((size_t)n * sizeof(int)), *space = malloc((size_t)n * sizeof(int));
	vec3 *in = malloc((size_t)(n + SAMPLES + 2) * sizeof *in), *uv = malloc((size_t)(n + 1) * sizeof *uv);
	for (int k = 0; k < n; k++) if (!l->by[k] || l->by[k] != l->by[(k + n - 1) % n]) { start = k; break; }
	for (int k = 0; k < n;) {
		int from = (start + k) % n, by = l->by[from], m = 1;
		if (by) while (k + m < n && l->by[(start + k + m) % n] == by) m++;
		double far = 0;
		for (int i = 0; i <= m; i++) {
			int j = (from + i) % n;
			vec2 p = l->at[j];
			in[i] = l->in[j];
			far = fmax(far, length(sub(in[i], in[0])));
			uv[i] = w->turned ? v3((p.y - w->from) * w->by, p.x + w->round, 0) : v3(p.x, p.y, 0);
		}
		if (!w->none) flat[a++] = polyline_entity(uv, m + 1, 10500);
		if (far > tolerance * 1e-3) {
			if (!by) {
				vec2 p = l->at[from], q = l->at[(from + 1) % n];
				int straight = s->kind == 'p' || ((s->kind == 'c' || s->kind == 'k') && fabs(p.x - q.x) < 1e-9);
				if (!straight) {
					m = SAMPLES;
					for (int i = 1; i <= m; i++) { vec2 r = { p.x + (q.x - p.x) * i / m, p.y + (q.y - p.y) * i / m }; in[i] = i == m ? l->in[(from + 1) % n] : on_surface(s, r); }
				}
			}
			space[b++] = edge_entity(by ? used[by - 1] : NULL, in, m + 1, place, tolerance);
		}
		k += by ? m : 1;
	}
	int id = 0;
	if (b) {
		int f = a ? joined(flat, a, 10500) : 0, c = joined(space, b, 10000);
		put_int(0); put_int(on); put_int(f); put_int(c); put_int(2);
		id = entity(142, 0, 0, 0, 10000);
	}
	free(flat); free(space); free(in); free(uv);
	if (l == &turned) { free(turned.at); free(turned.in); free(turned.by); }
	return id;
}

void iges_face(const surface *s, const loop *loops, int count, int outer, const curve *const *used, colour c, mat place, int whole, double tolerance)
{
	vec2 lo = { 1e300, 1e300 }, hi = { -1e300, -1e300 };
	for (int k = 0; k < loops[outer].n; k++) {
		vec2 p = loops[outer].at[k];
		lo.x = fmin(lo.x, p.x); lo.y = fmin(lo.y, p.y);
		hi.x = fmax(hi.x, p.x); hi.y = fmax(hi.y, p.y);
	}
	way w;
	int color = colour_entity(c), on = surface_entity(s, place, lo, hi, &w), edge = whole ? 0 : bound_entity(s, &loops[outer], 0, on, &w, used, place, tolerance), holes = 0;
	if (!whole && !edge) return;
	int *inner = malloc((size_t)count * sizeof *inner);
	for (int k = 0; k < count; k++) if (k != outer && loops[k].n > 2) {
		int id = bound_entity(s, &loops[k], 1, on, &w, used, place, tolerance);
		if (id) inner[holes++] = id;
	}
	put_int(on); put_int(!whole); put_int(holes); put_int(edge);
	for (int k = 0; k < holes; k++) put_int(inner[k]);
	free(inner);
	shell = grow(shell, &shell_room, shell_n + 1, sizeof *shell);
	shell[shell_n++] = entity(144, 0, 0, -color, 0);
	faces++;
}

/* The faces of one body stay together. */
void iges_shell(void)
{
	if (shell_n > 1) {
		put_int(shell_n);
		for (int k = 0; k < shell_n; k++) put_int(shell[k]);
		entity(402, 7, 0, 0, 0);
	}
	shell_n = 0;
}

/* ---- The file ---- */
static int section(FILE *f, const char *text, char letter)
{
	int lines = 0;
	for (size_t at = 0, n = strlen(text); at < n; at += 72) fprintf(f, "%-72.72s%c%7d\n", text + at, letter, ++lines);
	return lines;
}
static int text_value(char *to, size_t room, const char *text) { return snprintf(to, room, "%dH%s,", (int)strlen(text), text); }

/* Gives how many faces there are, -1 if it cannot be written. */
int iges_write(const char *path, const char *title)
{
	if (!faces) return 0;
	FILE *f = fopen(path, "wb");
	if (!f) return -1;
	const char *name = title;
	for (const char *s = title; *s; s++) if (*s == '/' || *s == '\\') name = s + 1;
	char plain[64], day[32], head[1024];
	snprintf(plain, sizeof plain, "%s", name);
	for (char *s = plain; *s; s++) if (*s < ' ' || *s > '~') *s = '_';
	time_t t = time(NULL);
	strftime(day, sizeof day, "%Y%m%d.%H%M%S", localtime(&t));
	int n = snprintf(head, sizeof head, "1H,,1H;,");
	n += text_value(head + n, sizeof head - (size_t)n, plain);
	n += text_value(head + n, sizeof head - (size_t)n, plain);
	n += snprintf(head + n, sizeof head - (size_t)n, "5HEECaS,5HEECaS,32,38,6,308,15,");
	n += text_value(head + n, sizeof head - (size_t)n, plain);
	n += snprintf(head + n, sizeof head - (size_t)n, "1.,2,2HMM,1,0.01,");
	n += text_value(head + n, sizeof head - (size_t)n, day);
	n += snprintf(head + n, sizeof head - (size_t)n, "1.E-05,10000.,,,11,0,");
	n += text_value(head + n, sizeof head - (size_t)n, day);
	head[n - 1] = ';';
	int s = section(f, "Bodies as trimmed surfaces, made by EECaS", 'S'), g = section(f, head, 'G');
	for (int k = 0; k < entry_n; k++) {
		const entry *e = &entries[k];
		fprintf(f, "%8d%8d%8d%8d%8d%8d%8d%8d%08dD%7d\n", e->type, e->first, 0, e->type == 314 ? 0 : 1, 0, 0, e->matrix, 0, e->parts, k * 2 + 1);
		fprintf(f, "%8d%8d%8d%8d%8d%8s%8s%8s%8dD%7d\n", e->type, 0, e->colour, e->lines, e->form, "", "", "", 0, k * 2 + 2);
	}
	fwrite(data.text, 1, (size_t)data.n, f);
	fprintf(f, "S%7dG%7dD%7dP%7d%40sT%7d\n", s, g, entry_n * 2, data_lines, "", 1);
	return fclose(f) ? -1 : faces;
}
