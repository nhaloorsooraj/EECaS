/*
 * step_mesh.c - makes triangles from the faces of a STEP file.
 *
 * A face is a surface and the edges around it. The edges become chains of points, once for both faces that share them, so that
 * nothing gapes. The chains are laid flat in the two numbers (u, v) of the surface, cut into triangles there, and those are cut
 * finer until they lie on the surface.
 */
#include "step.h"
#include "faces.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* === CONTROL KNOBS === */
#define TOLERANCE 0.02     /* mm between a triangle and the true surface */
#define WIDEST (M_PI / 6)  /* of an arc that one line stands for */
#define DEEPEST 5          /* times that a triangle is cut in halves */
#define MAX_DEGREE 15
#define MOST_POINTS (1 << 22)      /* control points of a surface */

static double tolerance;   /* in the units of the file */

/* ---- Curves and surfaces from control points ---- */

static int spread(value many, value knots, basis *b)
{
	int total = 0, k = 0;
	for (int i = 0; i < many.n; i++) {
		double times = step_at(many, i).d;      /* less than none would make room for fewer knots than are written */
		if (!(times >= 0 && times <= b->n + b->degree + 1 - total)) return 0;
		total += (int)times;
	}
	if (total != b->n + b->degree + 1) return 0;
	b->knots = malloc((size_t)total * sizeof(double));
	for (int i = 0; i < many.n; i++) for (int j = 0; j < (int)step_at(many, i).d; j++) b->knots[k++] = step_at(knots, i).d;
	return 1;
}
/* Without knots in the file: even ones, that hold on to both ends. */
static void even(basis *b)
{
	int total = b->n + b->degree + 1, spans = b->n - b->degree;
	b->knots = malloc((size_t)total * sizeof(double));
	for (int i = 0; i < total; i++) {
		int k = i - b->degree;
		b->knots[i] = k < 0 ? 0 : k > spans ? spans : k;
	}
}
static double low(const basis *b) { return b->knots[b->degree]; }
static double high(const basis *b) { return b->knots[b->n]; }

/* The first control point that counts at t, and how much each of degree + 1 counts. */
static int weights(const basis *b, double t, double *w)
{
	int p = b->degree, from = p, to = b->n;
	if (t < low(b)) t = low(b);
	if (t > high(b)) t = high(b);
	while (to - from > 1) { int m = (from + to) / 2; if (b->knots[m] <= t) from = m; else to = m; }
	while (from > p && b->knots[from] == b->knots[from + 1]) from--;
	double left[MAX_DEGREE + 1], right[MAX_DEGREE + 1];
	w[0] = 1;
	for (int j = 1; j <= p; j++) {
		left[j] = t - b->knots[from + 1 - j];
		right[j] = b->knots[from + j] - t;
		double keep = 0;
		for (int r = 0; r < j; r++) {
			double d = right[r + 1] + left[j - r], x = d != 0 ? w[r] / d : 0;
			w[r] = keep + right[r + 1] * x;
			keep = left[j - r] * x;
		}
		w[j] = keep;
	}
	return from - p;
}

static vec3 triple(int id)
{
	value list = step_get(step_first(id), 1);
	return v3(step_at(list, 0).d, step_at(list, 1).d, step_at(list, 2).d);
}


static curve **curves;     /* by the number of the record */

static curve *get_curve(int id)
{
	int p = step_first(id);
	if (p < 0) return NULL;
	if (curves[id]) return curves[id];
	const char *type = step_records[p].type;
	if (!strcmp(type, "SURFACE_CURVE") || !strcmp(type, "SEAM_CURVE") || !strcmp(type, "INTERSECTION_CURVE") || !strcmp(type, "TRIMMED_CURVE")) return get_curve(step_ref(p, 1));
	curve *c = calloc(1, sizeof *c);
	curves[id] = c;
	if (!strcmp(type, "LINE")) {
		int v = step_first(step_ref(p, 2));
		c->kind = 'l';
		c->from = triple(step_ref(p, 1));
		c->along = unit(triple(step_ref(v, 1)));
	} else if (!strcmp(type, "CIRCLE") || !strcmp(type, "ELLIPSE")) {
		c->kind = 'c';
		c->at = step_axes(step_ref(p, 1));
		c->a = step_number(p, 2);
		c->b = *type == 'C' ? c->a : step_number(p, 3);
	} else if (!strcmp(type, "POLYLINE")) {
		value list = step_get(p, 1);
		c->kind = 'p';
		c->t.degree = 1;
		c->t.n = list.n;
		c->points = malloc((size_t)(list.n + 1) * sizeof(vec3));
		for (int k = 0; k < list.n; k++) c->points[k] = triple(step_ref_at(list, k));
		even(&c->t);
	} else {
		/* A record of one part has its name first, one of several parts has not. */
		int whole = step_records[p].more < 0, s = whole ? p : step_part(id, "B_SPLINE_CURVE"), k = whole ? p : step_part(id, "B_SPLINE_CURVE_WITH_KNOTS");
		if (s < 0 || !strstr(type, whole ? "_CURVE" : "")) return c;
		value list = step_get(s, whole + 1);
		c->t.degree = (int)step_number(s, whole);
		c->t.n = list.n;
		if (list.kind != '(' || c->t.degree < 1 || c->t.degree > MAX_DEGREE || list.n <= c->t.degree) return c;
		c->t.closed = step_is(step_get(s, whole + 3), "T");
		int first = whole ? 6 : 0;
		if (k < 0 || step_get(k, first).kind != '(' || !spread(step_get(k, first), step_get(k, first + 1), &c->t)) even(&c->t);
		c->points = malloc((size_t)list.n * sizeof(vec3));
		for (int i = 0; i < list.n; i++) c->points[i] = triple(step_ref_at(list, i));
		int r = step_part(id, "RATIONAL_B_SPLINE_CURVE");
		if (r >= 0) {
			c->weight = malloc((size_t)list.n * sizeof(double));
			for (int i = 0; i < list.n; i++) c->weight[i] = step_at(step_get(r, 0), i).d;
		}
		c->kind = 's';
	}
	return c;
}

vec3 on_curve(const curve *c, double t)
{
	if (c->kind == 'l') return add(c->from, mul(c->along, t));
	if (c->kind == 'c') return put(c->at, v3(c->a * cos(t), c->b * sin(t), 0));
	double w[MAX_DEGREE + 1], sum = 0;
	int first = weights(&c->t, t, w);
	vec3 p = v3(0, 0, 0);
	for (int k = 0; k <= c->t.degree; k++) {
		double by = w[k] * (c->weight ? c->weight[first + k] : 1);
		p = add(p, mul(c->points[first + k], by));
		sum += by;
	}
	return sum != 0 ? mul(p, 1 / sum) : p;
}
double curve_from(const curve *c) { return c->kind == 'c' ? 0 : low(&c->t); }
double curve_to(const curve *c) { return c->kind == 'c' ? 2 * M_PI : high(&c->t); }

/* The place on a curve that is closest by this measure: a look at many, then closer around the best. */
typedef double (*far)(void *with, double t);
static double closest(const curve *c, far how_far, void *with)
{
	double a = curve_from(c), b = curve_to(c), best = a, least = 1e300;
	int n = c->kind == 'c' ? 24 : 6 * (c->t.n - c->t.degree) + 12;
	if (n > 400) n = 400;
	for (int k = 0; k <= n; k++) {
		double t = a + (b - a) * k / n, d = how_far(with, t);
		if (d < least) { least = d; best = t; }
	}
	double x = fmax(a, best - (b - a) / n), y = fmin(b, best + (b - a) / n);
	for (int k = 0; k < 45; k++) {
		double p = x + (y - x) * 0.381966, q = y - (y - x) * 0.381966;
		if (how_far(with, p) < how_far(with, q)) y = q; else x = p;
	}
	double t = (x + y) / 2;
	return how_far(with, t) < least ? t : best;
}
typedef struct { const curve *c; vec3 p, axis; double radius, height; } target;
static double to_point(void *with, double t) { target *g = with; return length(sub(on_curve(g->c, t), g->p)); }
double curve_place(const curve *c, vec3 p)
{
	if (c->kind == 'l') return dot(sub(p, c->from), c->along);
	if (c->kind == 'c') {
		vec3 q = put(inverse_rigid(c->at), p);
		double t = atan2(q.y / (c->b ? c->b : 1), q.x / (c->a ? c->a : 1));
		return t < 0 ? t + 2 * M_PI : t;
	}
	target g = { c, p, p, 0, 0 };
	return closest(c, to_point, &g);
}

/* ---- Edges ---- */
typedef struct { vec3 *at; int n, room; } chain;
static chain *edges;       /* by the number of the EDGE_CURVE */

static void push(chain *c, vec3 p)
{
	c->at = grow(c->at, &c->room, c->n + 1, sizeof *c->at);
	c->at[c->n++] = p;
}
static double off(vec3 a, vec3 b, vec3 p)
{
	vec3 d = sub(b, a);
	double l = dot(d, d);
	return length(sub(p, add(a, mul(d, l > 0 ? fmin(1, fmax(0, dot(sub(p, a), d) / l)) : 0))));
}
static void follow(chain *to, const curve *c, double t, double s, vec3 a, vec3 b, int depth)
{
	double m = (t + s) / 2;
	vec3 p = on_curve(c, m);
	if (depth > 0 && (off(a, b, p) > tolerance || off(a, b, on_curve(c, t + (s - t) * 0.27)) > tolerance)) {
		follow(to, c, t, m, a, p, depth - 1);
		push(to, p);
		follow(to, c, m, s, p, b, depth - 1);
	}
}
static int arc_steps(double radius, double angle)
{
	double step = radius > tolerance ? fmin(WIDEST, 2 * acos(1 - tolerance / radius)) : WIDEST;
	int n = (int)ceil(fabs(angle) / step - 1e-6);
	return n < 1 ? 1 : n;
}

static chain *get_edge(int id)
{
	chain *out = &edges[id];
	if (out->n) return out;
	int p = step_part(id, "EDGE_CURVE");
	if (p < 0) return out;
	vec3 a = triple(step_ref(step_first(step_ref(p, 1)), 1)), b = triple(step_ref(step_first(step_ref(p, 2)), 1));
	int same = step_ref(p, 1) == step_ref(p, 2) || length(sub(a, b)) < tolerance * 1e-3, right = !step_is(step_get(p, 4), "F");
	const curve *c = get_curve(step_ref(p, 3));
	push(out, a);
	if (c && (c->kind == 'c' || c->kind == 's' || c->kind == 'p')) {
		double t = curve_place(c, a), s = curve_place(c, b), round = curve_to(c) - curve_from(c);
		int turns = c->kind == 'c' || length(sub(on_curve(c, curve_from(c)), on_curve(c, curve_to(c)))) < tolerance * 0.1;
		if (turns) {
			if (same) s = t;
			if (right && s <= t + round * 1e-7) s += round;
			if (!right && s >= t - round * 1e-7) s -= round;
		} else if (same) { t = curve_from(c); s = curve_to(c); }
		if (c->kind == 'c') {
			int n = arc_steps(fmax(c->a, c->b), s - t);
			for (int k = 1; k < n; k++) push(out, on_curve(c, t + (s - t) * k / n));
		} else {
			/* Each stretch between two knots by itself. A closed curve may run over its own start. */
			double step = round / fmax(1, c->t.n - c->t.degree);
			int n = (int)ceil(fabs(s - t) / step), whole = 1;
			if (n < 2) n = 2;
			if (n > 200) n = 200;
			vec3 last = a;
			double was = t;
			curve copy = *c;
			for (int k = 1; k <= n; k++) {
				double now = t + (s - t) * k / n, x = was, y = now, lo = curve_from(c), hi = curve_to(c);
				if (turns) {
					double by = floor(((x + y) / 2 - lo) / round) * round;
					x = fmin(hi, fmax(lo, x - by));
					y = fmin(hi, fmax(lo, y - by));
				}
				vec3 q = k == n ? b : on_curve(c, y);
				follow(out, &copy, x, y, last, q, 7);
				if (k < n && (off(last, k + 1 < n ? on_curve(c, turns ? y + (y - x) > hi || y + (y - x) < lo ? y : y + (y - x) : y + (y - x)) : b, q) > tolerance * 0.3 || !whole)) { push(out, q); last = q; was = now; }
			}
		}
	}
	push(out, b);
	return out;
}

/* ---- Surfaces ---- */

vec3 on_surface(const surface *s, vec2 p)
{
	double c, n;
	switch (s->kind) {
	case 'p': return put(s->at, v3(p.x, p.y, 0));
	case 'c': return put(s->at, v3(s->r * cos(p.x), s->r * sin(p.x), p.y));
	case 'k': c = s->r + p.y * s->r2; return put(s->at, v3(c * cos(p.x), c * sin(p.x), p.y));
	case 'b': c = s->r * cos(p.y); return put(s->at, v3(c * cos(p.x), c * sin(p.x), s->r * sin(p.y)));
	case 't': c = s->r + s->r2 * cos(p.y); return put(s->at, v3(c * cos(p.x), c * sin(p.x), s->r2 * sin(p.y)));
	case 'e': return add(on_curve(s->c, p.x), mul(s->along, p.y));
	case 'r': {
		vec3 q = put(s->back, on_curve(s->c, p.y));
		c = cos(p.x); n = sin(p.x);
		return put(s->at, v3(q.x * c - q.y * n, q.x * n + q.y * c, q.z));
	}
	}
	if (s->around[0] > 0) p.x = low(&s->u) + fmod(fmod(p.x - low(&s->u), s->around[0]) + s->around[0], s->around[0]);
	if (s->around[1] > 0) p.y = low(&s->v) + fmod(fmod(p.y - low(&s->v), s->around[1]) + s->around[1], s->around[1]);
	double wu[MAX_DEGREE + 1], wv[MAX_DEGREE + 1], sum = 0;
	int a = weights(&s->u, p.x, wu), b = weights(&s->v, p.y, wv);
	vec3 o = v3(0, 0, 0);
	for (int i = 0; i <= s->u.degree; i++) for (int j = 0; j <= s->v.degree; j++) {
		int k = (a + i) * s->v.n + b + j;
		double by = wu[i] * wv[j] * (s->weight ? s->weight[k] : 1);
		o = add(o, mul(s->points[k], by));
		sum += by;
	}
	return sum != 0 ? mul(o, 1 / sum) : o;
}

static vec2 step_of(const surface *s)
{
	vec2 h = { 1e-4, 1e-4 };
	if (s->kind == 's') { h.x = (high(&s->u) - low(&s->u)) * 1e-5; h.y = (high(&s->v) - low(&s->v)) * 1e-5; }
	if (s->kind == 'e') h.x = s->c->kind == 'l' ? 1e-4 : (curve_to(s->c) - curve_from(s->c)) * 1e-5;
	if (s->kind == 'r') h.y = s->c->kind == 'l' ? 1e-4 : (curve_to(s->c) - curve_from(s->c)) * 1e-5;
	return h;
}
/* How the place moves with u and with v. At the end of a surface it is measured inwards. */
static void slopes(const surface *s, vec2 p, vec3 *du, vec3 *dv)
{
	vec2 h = step_of(s), a = p, b = p, c = p, d = p;
	a.x -= h.x; b.x += h.x; c.y -= h.y; d.y += h.y;
	if (s->kind == 's') {
		if (!s->around[0]) { a.x = fmax(a.x, low(&s->u)); b.x = fmin(b.x, high(&s->u)); }
		if (!s->around[1]) { c.y = fmax(c.y, low(&s->v)); d.y = fmin(d.y, high(&s->v)); }
	}
	*du = mul(sub(on_surface(s, b), on_surface(s, a)), 1 / fmax(b.x - a.x, 1e-300));
	*dv = mul(sub(on_surface(s, d), on_surface(s, c)), 1 / fmax(d.y - c.y, 1e-300));
}

static vec3 normal(const surface *s, vec2 p)
{
	double c = cos(p.x), n = sin(p.x);
	switch (s->kind) {
	case 'p': return turn(s->at, v3(0, 0, 1));
	case 'c': return turn(s->at, v3(c, n, 0));
	case 'k': return unit(turn(s->at, s->r + p.y * s->r2 < 0 ? v3(-c, -n, s->r2) : v3(c, n, -s->r2)));
	case 'b': return turn(s->at, v3(c * cos(p.y), n * cos(p.y), sin(p.y)));
	case 't': return turn(s->at, v3(c * cos(p.y), n * cos(p.y), sin(p.y)));
	}
	vec3 du, dv;
	slopes(s, p, &du, &dv);
	vec3 o = cross(du, dv);
	if (length(o) <= 1e-9 * (dot(du, du) + dot(dv, dv))) {
		/* At a tip: look a bit further in. */
		vec2 q = p;
		if (s->kind == 's') { q.x += ((low(&s->u) + high(&s->u)) / 2 - p.x) * 1e-3; q.y += ((low(&s->v) + high(&s->v)) / 2 - p.y) * 1e-3; }
		slopes(s, q, &du, &dv);
		o = cross(du, dv);
	}
	return unit(o);
}

static double to_profile(void *with, double t)
{
	target *g = with;
	vec3 q = on_curve(g->c, t);
	return hypot(hypot(dot(q, v3(1, 0, 0)), q.y) - g->radius, q.z - g->height);
}
static double to_line(void *with, double t)
{
	target *g = with;
	vec3 d = sub(g->p, on_curve(g->c, t));
	return length(sub(d, mul(g->axis, dot(d, g->axis))));
}

/* From a place in space to u and v. free_u: any u is right there, as at a pole. */
static vec2 flat(surface *s, vec3 p, const vec2 *near, int *free_u)
{
	vec3 q = put(s->back, p);
	vec2 o = { atan2(q.y, q.x), q.z };
	double wide = hypot(q.x, q.y), least = 1e300;
	*free_u = s->kind != 'p' && s->kind != 'c' && s->kind != 's' && s->kind != 'e' && wide < tolerance * 1e-2;
	switch (s->kind) {
	case 'p': o.x = q.x; o.y = q.y; return o;
	case 'c': case 'k':
		if (s->kind == 'k' && s->r + q.z * s->r2 < 0) o.x += M_PI;
		return o;
	case 'b': o.y = atan2(q.z, wide); return o;
	case 't': o.y = atan2(q.z, wide - s->r); return o;
	case 'e': {
		target g = { s->c, p, unit(s->along), 0, 0 };
		o.x = s->c->kind == 'l' || s->c->kind == 'c' ? curve_place(s->c, p) : closest(s->c, to_line, &g);
		if (s->c->kind == 'l') {
			/* A plane with crooked axes. */
			vec3 d = sub(p, s->c->from), n = cross(s->c->along, s->along);
			o.x = dot(cross(d, s->along), n) / dot(n, n);
		} else if (s->c->kind == 'c') o.x = closest(s->c, to_line, &g);
		o.y = dot(sub(p, on_curve(s->c, o.x)), s->along) / dot(s->along, s->along);
		return o;
	}
	case 'r': {
		curve moved = *s->c;       /* the profile in the axes of the surface */
		if (moved.kind == 'l') {
			moved.from = put(s->back, moved.from);
			moved.along = turn(s->back, moved.along);
			if (fabs(moved.along.z) > 1e-6) o.y = (q.z - moved.from.z) / moved.along.z;
			else {
				double b = moved.from.x * moved.along.x + moved.from.y * moved.along.y, c = dot(moved.from, moved.from) - moved.from.z * moved.from.z - wide * wide;
				double root = sqrt(fmax(0, b * b - c)), x = -b + root, y = -b - root;
				o.y = near && fabs(near->y - y) < fabs(near->y - x) ? y : x;
			}
		} else {
			if (moved.kind == 'c') moved.at = times(s->back, moved.at);
			else {
				moved.points = malloc((size_t)moved.t.n * sizeof(vec3));
				for (int k = 0; k < moved.t.n; k++) moved.points[k] = put(s->back, s->c->points[k]);
			}
			target g = { &moved, q, q, wide, q.z };
			o.y = closest(&moved, to_profile, &g);
			if (moved.kind != 'c') free(moved.points);
		}
		vec3 at = put(s->back, on_curve(s->c, o.y));
		o.x = atan2(q.y, q.x) - atan2(at.y, at.x);
		return o;
	}
	}
	if (near) { o = *near; least = length(sub(on_surface(s, o), p)); }
	if (!s->seen) {
		int a = 3 * (s->u.n - s->u.degree) + 5, b = 3 * (s->v.n - s->v.degree) + 5;
		if (a > 60) a = 60;
		if (b > 60) b = 60;
		s->seen = malloc((size_t)(a * b) * sizeof(vec3));
		s->seen_at = malloc((size_t)(a * b) * sizeof(vec2));
		for (int i = 0; i < a; i++) for (int j = 0; j < b; j++) {
			vec2 at = { low(&s->u) + (high(&s->u) - low(&s->u)) * i / (a - 1), low(&s->v) + (high(&s->v) - low(&s->v)) * j / (b - 1) };
			s->seen_at[s->seen_n] = at;
			s->seen[s->seen_n++] = on_surface(s, at);
		}
	}
	for (int round = 0; round < 2; round++) {
		if (round || !near) {
			double best = 1e300;
			vec2 start = o;
			for (int k = 0; k < s->seen_n; k++) {
				vec3 d = sub(s->seen[k], p);
				double l = dot(d, d);
				if (l < best) { best = l; start = s->seen_at[k]; }
			}
			if (sqrt(best) < least) { o = start; least = sqrt(best); }
		}
		vec2 t = o;
		for (int k = 0; k < 12; k++) {
			vec3 du, dv, d = sub(p, on_surface(s, t));
			slopes(s, t, &du, &dv);
			double a = dot(du, du), b = dot(du, dv), c = dot(dv, dv), x = dot(d, du), y = dot(d, dv), det = a * c - b * b;
			if (det <= 1e-14 * a * c) { t.x += a > 0 ? x / a : 0; t.y += c > 0 ? y / c : 0; }
			else { t.x += (c * x - b * y) / det; t.y += (a * y - b * x) / det; }
			if (!s->around[0]) t.x = fmin(high(&s->u), fmax(low(&s->u), t.x));
			if (!s->around[1]) t.y = fmin(high(&s->v), fmax(low(&s->v), t.y));
			double l = length(sub(on_surface(s, t), p));
			if (l < least) { least = l; o = t; }
			if (l < tolerance * 1e-3) break;
		}
		if (least < tolerance * 0.5) break;
	}
	return o;
}

static int closed_way(const surface *s, int in_v)
{
	double wide = 0;
	for (int k = 0; k <= 4; k++) {
		vec2 a, b;
		double t = (k + 0.13) / 4.3;
		if (in_v) { a.x = b.x = low(&s->u) + (high(&s->u) - low(&s->u)) * t; a.y = low(&s->v); b.y = high(&s->v); }
		else { a.y = b.y = low(&s->v) + (high(&s->v) - low(&s->v)) * t; a.x = low(&s->u); b.x = high(&s->u); }
		vec2 half = { (a.x + b.x) / 2, (a.y + b.y) / 2 };
		if (length(sub(on_surface(s, a), on_surface(s, b))) > tolerance * 0.1) return 0;
		wide = fmax(wide, length(sub(on_surface(s, a), on_surface(s, half))));
	}
	return wide > tolerance;
}

static int get_surface(int id, surface *s)
{
	int p = step_first(id);
	memset(s, 0, sizeof *s);
	if (p < 0) return 0;
	const char *type = step_records[p].type;
	s->around[0] = 2 * M_PI;
	if (step_records[p].more < 0 && !strstr(type, "SPLINE") && !strstr(type, "SURFACE_OF")) s->at = step_axes(step_ref(p, 1));
	s->r = step_number(p, 2);
	if (!strcmp(type, "PLANE")) { s->kind = 'p'; s->around[0] = 0; }
	else if (!strcmp(type, "CYLINDRICAL_SURFACE")) s->kind = 'c';
	else if (!strcmp(type, "CONICAL_SURFACE")) { double angle = step_number(p, 3); s->kind = 'k'; s->r2 = tan(angle > M_PI / 2 ? angle * M_PI / 180 : angle); }
	else if (!strcmp(type, "SPHERICAL_SURFACE")) s->kind = 'b';
	else if (!strcmp(type, "TOROIDAL_SURFACE") || !strcmp(type, "DEGENERATE_TOROIDAL_SURFACE")) { s->kind = 't'; s->r2 = step_number(p, 3); s->around[1] = 2 * M_PI; }
	else if (!strcmp(type, "SURFACE_OF_LINEAR_EXTRUSION")) {
		int v = step_first(step_ref(p, 2));
		s->c = get_curve(step_ref(p, 1));
		if (!s->c || !s->c->kind || s->c->kind == 'p') return 0;
		s->along = mul(unit(triple(step_ref(v, 1))), step_number(v, 2) ? step_number(v, 2) : 1);
		s->at = identity();
		s->kind = 'e';
		s->around[0] = s->c->kind == 'c' ? 2 * M_PI : s->c->kind == 's' && length(sub(on_curve(s->c, curve_from(s->c)), on_curve(s->c, curve_to(s->c)))) < tolerance * 0.1 ? curve_to(s->c) - curve_from(s->c) : 0;
	} else if (!strcmp(type, "SURFACE_OF_REVOLUTION")) {
		s->c = get_curve(step_ref(p, 1));
		if (!s->c || !s->c->kind || s->c->kind == 'p') return 0;
		s->at = step_axes(step_ref(p, 2));
		s->kind = 'r';
		if (s->c->kind == 'c') s->around[1] = 2 * M_PI;
	} else {
		int whole = step_records[p].more < 0, b = whole ? p : step_part(id, "B_SPLINE_SURFACE"), k = whole ? p : step_part(id, "B_SPLINE_SURFACE_WITH_KNOTS");
		if (b < 0 || (whole && !strstr(type, "_SURFACE"))) return 0;
		value rows = step_get(b, whole + 2);
		s->u.degree = (int)step_number(b, whole);
		s->v.degree = (int)step_number(b, whole + 1);
		s->u.n = rows.n;
		s->v.n = step_at(rows, 0).n;
		if (rows.kind != '(' || s->u.degree < 1 || s->v.degree < 1 || s->u.degree > MAX_DEGREE || s->v.degree > MAX_DEGREE || s->u.n <= s->u.degree || s->v.n <= s->v.degree || s->u.n > MOST_POINTS / s->v.n) return 0;
		int first = whole ? 8 : 0;
		if (k < 0 || step_get(k, first).kind != '(' || !spread(step_get(k, first), step_get(k, first + 2), &s->u)) even(&s->u);
		if (k < 0 || step_get(k, first).kind != '(' || !spread(step_get(k, first + 1), step_get(k, first + 3), &s->v)) even(&s->v);
		s->points = malloc((size_t)(s->u.n * s->v.n) * sizeof(vec3));
		int r = step_part(id, "RATIONAL_B_SPLINE_SURFACE");
		if (r >= 0) s->weight = malloc((size_t)(s->u.n * s->v.n) * sizeof(double));
		for (int i = 0; i < s->u.n; i++) for (int j = 0; j < s->v.n; j++) {
			s->points[i * s->v.n + j] = triple(step_ref_at(step_at(rows, i), j));
			if (r >= 0) s->weight[i * s->v.n + j] = step_at(step_at(step_get(r, 0), i), j).d;
		}
		s->at = identity();
		s->kind = 's';
		s->around[0] = 0;
		if (closed_way(s, 0)) s->around[0] = high(&s->u) - low(&s->u);
		if (closed_way(s, 1)) s->around[1] = high(&s->v) - low(&s->v);
	}
	s->back = inverse_rigid(s->at);
	return 1;
}
static void drop_surface(surface *s)
{
	free(s->u.knots); free(s->v.knots); free(s->points); free(s->weight); free(s->seen); free(s->seen_at);
}

/* ---- Faces ---- */

typedef struct { surface *s; const vec2 *at; const vec3 *in; } polygon;

static double cut_price(void *with, int a, int b)
{
	polygon *p = with;
	double l = length(sub(p->in[a], p->in[b]));
	if (p->s->kind == 'p') return l;
	vec2 m = { (p->at[a].x + p->at[b].x) / 2, (p->at[a].y + p->at[b].y) / 2 };
	return l + 50 * off(p->in[a], p->in[b], on_surface(p->s, m));
}

typedef struct { vec2 at; vec3 in, up; } corner;
typedef struct { surface *s; mat place; colour c; int turned; } painter;

static void lay(painter *w, corner a, corner b, corner c, int fixed, int depth)
{
	/* Bit k of fixed: the side behind corner k is an edge of the face, and stays whole. */
	corner q[3] = { a, b, c }, m[3];
	int cut = 0;
	if (depth > 0 && w->s->kind != 'p') for (int k = 0; k < 3; k++) {
		corner *x = &q[k], *y = &q[(k + 1) % 3];
		if (fixed >> k & 1) continue;
		m[k].at.x = (x->at.x + y->at.x) / 2;
		m[k].at.y = (x->at.y + y->at.y) / 2;
		m[k].in = on_surface(w->s, m[k].at);
		if (off(x->in, y->in, m[k].in) > tolerance || (dot(x->up, y->up) < 0.7 && length(sub(x->in, y->in)) > tolerance * 4)) { m[k].up = normal(w->s, m[k].at); cut |= 1 << k; }
	}
	int n = (cut & 1) + (cut >> 1 & 1) + (cut >> 2 & 1);
	if (n == 3) {
		lay(w, q[0], m[0], m[2], (fixed & 1) | (fixed & 4), depth - 1);
		lay(w, m[0], q[1], m[1], (fixed & 1) | (fixed & 2), depth - 1);
		lay(w, m[2], m[1], q[2], (fixed & 2) | (fixed & 4), depth - 1);
		lay(w, m[0], m[1], m[2], 0, depth - 1);
	} else if (n) {
		/* Side k is cut, and with two of them also the one behind it. */
		int k = n == 1 ? (cut == 1 ? 0 : cut == 2 ? 1 : 2) : (cut == 3 ? 0 : cut == 6 ? 1 : 2);
		int i = (k + 1) % 3, j = (k + 2) % 3, f0 = fixed >> k & 1, f1 = fixed >> i & 1, f2 = fixed >> j & 1;
		if (n == 1) {
			lay(w, q[k], m[k], q[j], f0 | f2 << 2, depth - 1);
			lay(w, m[k], q[i], q[j], f0 | f1 << 1, depth - 1);
		} else {
			lay(w, m[k], q[i], m[i], f0 | f1 << 1, depth - 1);
			lay(w, m[k], m[i], q[j], f1 << 1, depth - 1);
			lay(w, q[k], m[k], q[j], f0 | f2 << 2, depth - 1);
		}
	} else {
		vec3 p[3], up[3];
		for (int k = 0; k < 3; k++) {
			int to = w->turned ? 2 - k : k;
			p[to] = put(w->place, q[k].in);
			up[to] = turn(w->place, mul(q[k].up, w->turned ? -1 : 1));
		}
		if (length(cross(sub(p[1], p[0]), sub(p[2], p[0]))) > 0) mesh_triangle(w->c, p, up);
	}
}

static void add_corner(loop *l, vec2 at, vec3 in, int by)
{
	l->by = grow(l->by, &l->room3, l->n + 1, sizeof *l->by);
	l->by[l->n] = by;
	l->at = grow(l->at, &l->room, l->n + 1, sizeof *l->at);
	l->in = grow(l->in, &l->room2, l->n + 1, sizeof *l->in);
	l->at[l->n] = at;
	l->in[l->n++] = in;
}
static double nearer(double x, double to, double around) { return around > 0 ? x + round((to - x) / around) * around : x; }
static void move_loop(loop *l, int axis, double by) { for (int k = 0; k < l->n; k++) { if (axis) l->at[k].y += by; else l->at[k].x += by; } }
static double *along_axis(vec2 *p, int axis) { return axis ? &p->y : &p->x; }

static const curve **used;     /* the curve of each turn of an edge in this face */
static int used_n, used_room;

/* The points of a bound, in u and v that run on where the surface comes round. */
static void read_loop(surface *s, int bound, loop *l)
{
	memset(l, 0, sizeof *l);
	int b = step_first(bound), ring = step_ref(b, 1), right = !step_is(step_get(b, 2), "F");
	chain all = { 0 };
	int *by = NULL, by_room = 0;
	value list = step_get(step_part(ring, "EDGE_LOOP"), 1);
	for (int k = 0; k < list.n; k++) {
		int o = step_part(step_ref_at(list, right ? k : list.n - 1 - k), "ORIENTED_EDGE");
		chain *e = get_edge(step_ref(o, 3));
		int line = step_part(step_ref(o, 3), "EDGE_CURVE");
		used = grow(used, &used_room, used_n + 1, sizeof *used);
		used[used_n++] = line < 0 ? NULL : get_curve(step_ref(line, 3));
		int forward = (!step_is(step_get(o, 4), "F")) == right;
		for (int i = 0; i + 1 < e->n; i++) {
			vec3 p = e->at[forward ? i : e->n - 1 - i];
			if (!all.n || length(sub(all.at[all.n - 1], p)) > tolerance * 1e-4) push(&all, p);
			by = grow(by, &by_room, all.n, sizeof *by);
			by[all.n - 1] = used_n;
		}
	}
	list = step_get(step_part(ring, "POLY_LOOP"), 1);
	for (int k = 0; k < list.n; k++) push(&all, triple(step_ref_at(list, right ? k : list.n - 1 - k)));
	if (!by) by = calloc((size_t)all.n + 1, sizeof *by);
	while (all.n > 1 && length(sub(all.at[0], all.at[all.n - 1])) <= tolerance * 1e-4) all.n--;
	/* At a pole any u is right: go there with the u before it, and leave with that behind it. */
	int from = 0, any = 0;
	vec2 now = { 0, 0 };
	for (; from < all.n; from++) { now = flat(s, all.at[from], NULL, &any); if (!any) break; }
	if (from == all.n) { free(all.at); free(by); return; }
	add_corner(l, now, all.at[from], by[from]);
	int waits = 0;
	vec2 first = now;
	for (int k = 1; k <= all.n; k++) {
		vec3 p = all.at[(from + k) % all.n];
		vec2 q = flat(s, p, &now, &any);
		if (any) { q.x = now.x; add_corner(l, q, p, by[(from + k) % all.n]); now.y = q.y; waits = 1; continue; }
		q.x = nearer(q.x, now.x, s->around[0]);
		q.y = nearer(q.y, now.y, s->around[1]);
		if (waits) { vec2 z = { q.x, now.y }; add_corner(l, z, l->in[l->n - 1], l->by[l->n - 1]); waits = 0; }
		if (k < all.n) add_corner(l, q, p, by[(from + k) % all.n]);
		now = q;
	}
	for (int axis = 0; axis < 2; axis++) if (s->around[axis] > 0) l->winds[axis] = (int)round((*along_axis(&now, axis) - *along_axis(&first, axis)) / s->around[axis]);
	for (int k = 0; k < l->n; k++) { vec2 a = l->at[k], c = l->at[(k + 1) % l->n]; l->area += (a.x * c.y - c.x * a.y) / 2; }
	free(all.at);
	free(by);
}

/* One bound that goes around the surface has its other end at a pole or tip, two have the surface between them. */
static void close_round(surface *s, loop *loops, int count, int axis, int turned)
{
	int a = -1, b = -1;
	double around = s->around[axis];
	for (int k = 0; k < count; k++) if (loops[k].winds[axis]) {
		/* With the surface on the left of its way, the one that goes up is at the lower end. */
		int up = (loops[k].winds[axis] > 0) == ((axis == 0) == !turned);
		if (up && a < 0) a = k; else if (!up && b < 0) b = k; else if (b < 0) b = k; else if (a < 0) a = k;
	}
	int one = a >= 0 ? a : b;
	loop *l = &loops[one], out = { 0 };
	/* Start where no hole is cut by the seam. */
	int start = 0;
	for (int tries = 0; tries < l->n; tries++) {
		int clear = 1;
		double x = *along_axis(&l->at[tries], axis);
		for (int k = 0; k < count && clear; k++) if (loops[k].n && !loops[k].winds[axis]) {
			double lo = 1e300, hi = -1e300;
			for (int i = 0; i < loops[k].n; i++) { double y = *along_axis(&loops[k].at[i], axis); lo = fmin(lo, y); hi = fmax(hi, y); }
			double y = nearer(x, (lo + hi) / 2, around);
			clear = y <= lo || y >= hi;
		}
		if (clear) { start = tries; break; }
	}
	double way = l->winds[axis] > 0 ? around : -around;
	for (int k = 0; k <= l->n; k++) {
		int i = (start + k) % l->n;
		vec2 p = l->at[i];
		if (start + k >= l->n) *along_axis(&p, axis) += way;
		add_corner(&out, p, l->in[i], k < l->n ? l->by[i] : 0);
	}
	vec2 last = out.at[out.n - 1], begin = out.at[0];
	if (a >= 0 && b >= 0) {
		loop *m = &loops[b];
		if (m->winds[axis] == l->winds[axis]) {      /* both the same way round: turn one */
			for (int i = 0, j = m->n - 1; i < j; i++, j--) { vec2 t = m->at[i]; vec3 u = m->in[i]; m->at[i] = m->at[j]; m->in[i] = m->in[j]; m->at[j] = t; m->in[j] = u; }
			for (int i = 0, j = m->n - 2; i < j; i++, j--) { int t = m->by[i]; m->by[i] = m->by[j]; m->by[j] = t; }
			m->winds[axis] = -m->winds[axis];
		}
		int best = 0;
		double least = 1e300;
		for (int k = 0; k < m->n; k++) {
			double x = *along_axis(&m->at[k], axis), d = fabs(nearer(x, *along_axis(&last, axis), around) - *along_axis(&last, axis));
			if (d < least) { least = d; best = k; }
		}
		double by = nearer(*along_axis(&m->at[best], axis), *along_axis(&last, axis), around) - *along_axis(&m->at[best], axis);
		if (s->around[!axis] > 0) {
			/* On a ring the other end lies further on, never back. */
			double x = *along_axis(&m->at[best], !axis), y = *along_axis(&last, !axis), r = s->around[!axis];
			double up = axis == 0 ? 1 : -1;
			if ((l->winds[axis] > 0) != (up > 0)) up = -up;
			if (axis == 1) up = l->winds[axis] > 0 ? -1 : 1;
			while ((x - y) * up <= 1e-9) x += up * r;
			while ((x - y) * up > r + 1e-9) x -= up * r;
			move_loop(m, !axis, x - *along_axis(&m->at[best], !axis));
		}
		for (int k = 0; k <= m->n; k++) {
			int i = (best + k) % m->n;
			vec2 p = m->at[i];
			*along_axis(&p, axis) += by - (best + k >= m->n ? way : 0);
			add_corner(&out, p, m->in[i], k < m->n ? m->by[i] : 0);
		}
		m->n = 0;
	} else if (axis == 0 && (s->kind == 'b' || s->kind == 'k' || s->kind == 'r' || s->kind == 's')) {
		int up = (l->winds[0] > 0) == !turned;
		double tip = s->kind == 'b' ? (up ? M_PI / 2 : -M_PI / 2) : s->kind == 'k' ? -s->r / (s->r2 ? s->r2 : 1) : s->kind == 's' ? (up ? high(&s->v) : low(&s->v)) : s->c->kind == 'l' ? last.y : up ? curve_to(s->c) : curve_from(s->c);
		vec2 p = { last.x, tip }, q = { begin.x, tip };
		add_corner(&out, p, on_surface(s, p), 0);
		add_corner(&out, q, on_surface(s, q), 0);
	} else if (axis == 1 && s->kind == 's') {
		int up = (l->winds[1] > 0) == !turned;
		double tip = up ? low(&s->u) : high(&s->u);
		vec2 p = { tip, last.y }, q = { tip, begin.y };
		add_corner(&out, p, on_surface(s, p), 0);
		add_corner(&out, q, on_surface(s, q), 0);
	}
	free(l->at);
	free(l->in);
	free(l->by);
	for (int k = 0; k < out.n; k++) { vec2 p = out.at[k], q = out.at[(k + 1) % out.n]; out.area += (p.x * q.y - q.x * p.y) / 2; }
	*l = out;
}

static int unknown_surfaces;

static void draw_face(int id, colour c, mat place)
{
	int f = step_part(id, "ADVANCED_FACE");
	if (f < 0) f = step_part(id, "FACE_SURFACE");
	if (f < 0) return;
	surface s;
	if (!get_surface(step_ref(f, 2), &s)) { unknown_surfaces++; return; }
	int turned = step_is(step_get(f, 3), "F");
	value bounds = step_get(f, 1);
	loop *loops = calloc((size_t)bounds.n + 1, sizeof *loops);
	int count = 0, total = 0, whole = 0;
	used_n = 0;
	for (int k = 0; k < bounds.n; k++) { read_loop(&s, step_ref_at(bounds, k), &loops[count]); if (loops[count].n > 1) count++; }
	for (int axis = 0; axis < 2; axis++) for (int k = 0; k < count; k++) if (loops[k].winds[axis]) { close_round(&s, loops, count, axis, turned); break; }
	if (!count && (s.kind == 'b' || s.kind == 't')) {
		/* A whole ball or ring has no edges. */
		double lo = s.kind == 'b' ? -M_PI / 2 : 0, hi = s.kind == 'b' ? M_PI / 2 : 2 * M_PI;
		for (int k = 0; k < 4; k++) { vec2 p = { k == 1 || k == 2 ? 2 * M_PI : 0, k > 1 ? hi : lo }; add_corner(&loops[0], p, on_surface(&s, p), 0); }
		loops[0].area = 1;
		count = whole = 1;
	}
	int outer = 0;
	for (int k = 0; k < count; k++) { total += loops[k].n; if (loops[k].n && fabs(loops[k].area) > fabs(loops[outer].area)) outer = k; }
	if (iges_open()) { if (count && loops[outer].n >= 3) iges_face(&s, loops, count, outer, used, c, place, whole, tolerance); }
	else if (count && loops[outer].n >= 3) {
		/* All corners in one list, the outer ones counter-clockwise, holes the other way and joined to it by a cut. */
		vec2 *at = malloc((size_t)total * sizeof *at), *even_at = malloc((size_t)total * sizeof *at);
		vec3 *in = malloc((size_t)total * sizeof *in);
		int *next = malloc((size_t)total * sizeof(int)), *ring = malloc((size_t)(total + 2 * count) * sizeof(int)), *out = malloc((size_t)(total + 2 * count) * 3 * sizeof(int));
		int n = 0, m = 0;
		vec2 lo = { 1e300, 1e300 }, hi = { -1e300, -1e300 };
		for (int k = 0; k < loops[outer].n; k++) {
			lo.x = fmin(lo.x, loops[outer].at[k].x); lo.y = fmin(lo.y, loops[outer].at[k].y);
			hi.x = fmax(hi.x, loops[outer].at[k].x); hi.y = fmax(hi.y, loops[outer].at[k].y);
		}
		for (int j = 0; j < count; j++) {
			loop *l = &loops[j == 0 ? outer : j == outer ? 0 : j];
			if (l->n < 3) continue;
			if (j) for (int axis = 0; axis < 2; axis++) {
				double mid = 0;
				for (int k = 0; k < l->n; k++) mid += *along_axis(&l->at[k], axis) / l->n;
				move_loop(l, axis, nearer(mid, axis ? (lo.y + hi.y) / 2 : (lo.x + hi.x) / 2, s.around[axis]) - mid);
			}
			int first = n, back = (l->area < 0) == (j == 0);
			for (int k = 0; k < l->n; k++) {
				int i = back ? l->n - 1 - k : k;
				at[n] = l->at[i];
				in[n] = l->in[i];
				next[n] = first + (k + 1) % l->n;
				n++;
			}
		}
		/* u and v at the same scale, for corners that are not too sharp. */
		vec3 du, dv;
		vec2 mid = { (lo.x + hi.x) / 2, (lo.y + hi.y) / 2 };
		slopes(&s, mid, &du, &dv);
		double su = length(du), sv = length(dv);
		if (!(su > 1e-9)) su = 1;
		if (!(sv > 1e-9)) sv = 1;
		for (int k = 0; k < n; k++) { even_at[k].x = at[k].x * su; even_at[k].y = at[k].y * sv; }
		int outer_n = loops[outer].n;
		for (int k = 0; k < outer_n; k++) ring[m++] = k;
		/* Holes from the right to the left, each joined to the closest corner that sees it. */
		char *done = calloc((size_t)n + 1, 1);
		for (;;) {
			int right = -1;
			for (int k = outer_n; k < n; k++) if (!done[k] && (right < 0 || even_at[k].x > even_at[right].x)) right = k;
			if (right < 0) break;
			int best = -1;
			double least = 1e300;
			for (int pass = 0; pass < 2 && best < 0; pass++) for (int k = 0; k < m; k++) {
				vec2 a = even_at[ring[k]], b = even_at[right];
				double d = hypot(a.x - b.x, a.y - b.y);
				if (d >= least || (!pass && a.x < b.x)) continue;
				int free_way = 1;
				/* The corner has to look into the face here. */
				vec2 p = even_at[ring[(k + m - 1) % m]], q = even_at[ring[(k + 1) % m]];
				#define SIDE(a, b, c) (((b).x - (a).x) * ((c).y - (a).y) - ((b).y - (a).y) * ((c).x - (a).x))
				if (SIDE(p, a, q) >= 0) free_way = SIDE(p, a, b) >= 0 && SIDE(a, q, b) >= 0;
				else free_way = SIDE(p, a, b) >= 0 || SIDE(a, q, b) >= 0;
				for (int i = 0; i < m && free_way; i++) {
					vec2 x = even_at[ring[i]], y = even_at[ring[(i + 1) % m]];
					if ((x.x == a.x && x.y == a.y) || (y.x == a.x && y.y == a.y)) continue;
					if (SIDE(a, b, x) * SIDE(a, b, y) <= 0 && SIDE(x, y, a) * SIDE(x, y, b) <= 0) free_way = 0;
				}
				if (free_way) { least = d; best = k; }
			}
			int size = 0;
			for (int k = right;;) { done[k] = 1; size++; k = next[k]; if (k == right) break; }
			if (best < 0) continue;
			memmove(ring + best + size + 3, ring + best + 1, (size_t)(m - best - 1) * sizeof(int));
			int to = best + 1;
			for (int k = right, i = 0; i <= size; i++, k = next[k]) ring[to++] = k;
			ring[to] = ring[best];
			m += size + 2;
		}
		free(done);
		polygon shape = { &s, at, in };
		int got = cut_polygon(even_at, ring, m, out, cut_price, &shape);
		vec3 *up = malloc((size_t)n * sizeof *up);
		for (int k = 0; k < n; k++) up[k] = normal(&s, at[k]);
		painter w = { &s, place, c, turned };
		for (int t = 0; t < got; t++) {
			corner q[3];
			int fixed = 0;
			for (int k = 0; k < 3; k++) {
				int i = out[t * 3 + k], j = out[t * 3 + (k + 1) % 3];
				q[k].at = at[i]; q[k].in = in[i]; q[k].up = up[i];
				if (next[i] == j || next[j] == i) fixed |= 1 << k;
			}
			lay(&w, q[0], q[1], q[2], fixed, DEEPEST);
		}
		free(at); free(even_at); free(in); free(next); free(ring); free(out); free(up);
	}
	for (int k = 0; k <= bounds.n; k++) { free(loops[k].at); free(loops[k].in); free(loops[k].by); }
	free(loops);
	drop_surface(&s);
}

/* ---- Colours ---- */
static int *style_of, highest;     /* record -> its STYLED_ITEM */

static int look_for_colour(int id, colour *c, int depth)
{
	int p = step_first(id), found = 0;
	if (p < 0 || depth > 12) return 0;
	const char *type = step_records[p].type;
	if (!strcmp(type, "COLOUR_RGB")) { c->r = (float)step_number(p, 1); c->g = (float)step_number(p, 2); c->b = (float)step_number(p, 3); return 1; }
	if (!strcmp(type, "DRAUGHTING_PRE_DEFINED_COLOUR")) {
		static const struct { const char *name; float r, g, b; } known[] = { { "red", 1, 0, 0 }, { "green", 0, 1, 0 }, { "blue", 0, 0, 1 }, { "yellow", 1, 1, 0 },
			{ "magenta", 1, 0, 1 }, { "cyan", 0, 1, 1 }, { "black", 0, 0, 0 }, { "white", 1, 1, 1 } };
		value v = step_get(p, 0);
		for (int k = 0; k < 8; k++) if ((int)strlen(known[k].name) == v.n && !strncmp(step_text + v.a, known[k].name, (size_t)v.n)) { c->r = known[k].r; c->g = known[k].g; c->b = known[k].b; }
		return 1;
	}
	if (!strcmp(type, "SURFACE_STYLE_TRANSPARENT")) { c->a = (float)(1 - step_number(p, 0)); return 0; }
	if (!strcmp(type, "CURVE_STYLE") || !strcmp(type, "POINT_STYLE")) return 0;
	for (int k = 0; k < step_records[p].n; k++) {
		value v = step_get(p, k);
		if (v.kind == '#') found |= look_for_colour(v.a, c, depth + 1);
		for (int i = 0; v.kind == '(' && i < v.n; i++) if (step_at(v, i).kind == '#') found |= look_for_colour(step_ref_at(v, i), c, depth + 1);
	}
	return found;
}
static colour colour_of(int id, colour otherwise)
{
	colour c = otherwise;
	if (!style_of[id]) return c;
	value list = step_get(step_first(style_of[id]), 1);
	c.a = 1;
	int found = 0;
	for (int k = 0; k < list.n; k++) found |= look_for_colour(step_ref_at(list, k), &c, 0);
	return found ? c : otherwise;
}

/* ---- Bodies, and where they are ---- */
static void draw_item(int id, colour c, mat place, int depth);

static void draw_shell(int id, colour c, mat place)
{
	int p = step_first(id);
	c = colour_of(id, c);
	if (p >= 0 && !strcmp(step_records[p].type, "ORIENTED_CLOSED_SHELL")) { draw_shell(step_ref(p, 2), c, place); return; }
	value list = step_get(p, 1);
	for (int k = 0; k < list.n; k++) draw_face(step_ref_at(list, k), colour_of(step_ref_at(list, k), c), place);
	if (iges_open()) iges_shell();
}

typedef struct { int child, parent; mat place; int equal; } link;
static link *links;
static int link_count, link_room;
static char *is_child;
static int *drawn_by, drawing;      /* body -> the shape at the top that has it */

static void draw_shape(int id, colour c, mat place, int depth, int from)
{
	int p = step_first(id);
	if (p < 0 || depth > 40) return;
	c = colour_of(id, c);
	value list = step_get(p, 1);
	for (int k = 0; k < list.n; k++) draw_item(step_ref_at(list, k), c, place, depth);
	for (int k = 0; k < link_count; k++) {
		if (links[k].equal) {
			int other = links[k].child == id ? links[k].parent : links[k].parent == id ? links[k].child : 0;
			if (other && other != from) draw_shape(other, c, place, depth + 1, id);
		} else if (links[k].parent == id) draw_shape(links[k].child, c, times(place, links[k].place), depth + 1, 0);
	}
}

static void draw_item(int id, colour c, mat place, int depth)
{
	int p = step_first(id);
	if (p < 0) return;
	const char *type = step_records[p].type;
	/* Some programs name a body once more for its size or its surface. */
	if (drawn_by[id] && drawn_by[id] != drawing) return;
	drawn_by[id] = drawing;
	c = colour_of(id, c);
	if (!strcmp(type, "MANIFOLD_SOLID_BREP") || !strcmp(type, "FACETED_BREP")) draw_shell(step_ref(p, 1), c, place);
	else if (!strcmp(type, "BREP_WITH_VOIDS")) {
		draw_shell(step_ref(p, 1), c, place);
		for (int k = 0; k < step_get(p, 2).n; k++) draw_shell(step_ref_at(step_get(p, 2), k), c, place);
	} else if (!strcmp(type, "SHELL_BASED_SURFACE_MODEL")) for (int k = 0; k < step_get(p, 1).n; k++) draw_shell(step_ref_at(step_get(p, 1), k), c, place);
	else if (!strcmp(type, "MAPPED_ITEM")) {
		int map = step_first(step_ref(p, 1));
		mat from = step_axes(step_ref(map, 0)), to = step_axes(step_ref(p, 2));
		draw_shape(step_ref(map, 1), c, times(place, times(to, inverse_rigid(from))), depth + 1, 0);
	}
}

static int is_shape(int id) { const char *t = step_type(id); size_t n = strlen(t); return n > 14 && !strcmp(t + n - 14, "REPRESENTATION") && !strstr(t, "DEFINITION") && !strstr(t, "PRESENTATION_REP") && !strstr(t, "PROPERTY"); }

static void find_links(void)
{
	for (int id = 1; id <= highest; id++) {
		int r = step_part(id, "REPRESENTATION_RELATIONSHIP"), how = step_part(id, "REPRESENTATION_RELATIONSHIP_WITH_TRANSFORMATION");
		if (r < 0) r = step_part(id, "SHAPE_REPRESENTATION_RELATIONSHIP");
		if (r < 0) continue;
		if (step_records[r].n < 4) continue;
		link l = { step_ref(r, 2), step_ref(r, 3), identity(), how < 0 };
		if (how >= 0) {
			int t = step_first(step_ref(how, 0));
			mat a = step_axes(step_ref(t, 2)), b = step_axes(step_ref(t, 3));
			value in = step_get(step_first(l.child), 1);
			int swapped = 0, own = 0;
			for (int k = 0; k < in.n; k++) { own |= step_ref_at(in, k) == step_ref(t, 2); swapped |= step_ref_at(in, k) == step_ref(t, 3); }
			if (swapped && !own) { mat m = a; a = b; b = m; }
			l.place = times(b, inverse_rigid(a));
			is_child[l.child] = 1;
		}
		links = grow(links, &link_room, link_count + 1, sizeof *links);
		links[link_count++] = l;
	}
	/* The same body under another number is a child as well. */
	for (int again = 1; again;) {
		again = 0;
		for (int k = 0; k < link_count; k++) if (links[k].equal && is_child[links[k].child] != is_child[links[k].parent]) { is_child[links[k].child] = is_child[links[k].parent] = 1; again = 1; }
	}
}

int read_step(const char *text, size_t size)
{
	highest = step_open(text, size);
	if (!highest) return 0;
	double unit_size = step_unit();
	tolerance = TOLERANCE / unit_size;
	size_t n = (size_t)highest + 1;
	curves = calloc(n, sizeof *curves);
	edges = calloc(n, sizeof *edges);
	style_of = calloc(n, sizeof *style_of);
	is_child = calloc(n, 1);
	drawn_by = calloc(n, sizeof *drawn_by);
	for (int id = 1; id <= highest; id++) {
		int p = step_part(id, "STYLED_ITEM");
		if (p < 0) p = step_part(id, "OVER_RIDING_STYLED_ITEM");
		if (p >= 0 && step_ref(p, 2) && step_ref(p, 2) <= highest) style_of[step_ref(p, 2)] = id;
	}
	find_links();
	/* What a MAPPED_ITEM draws is not drawn by itself. */
	for (int id = 1; id <= highest; id++) { int p = step_part(id, "REPRESENTATION_MAP"); if (p >= 0 && step_ref(p, 1)) is_child[step_ref(p, 1)] = 1; }
	mat scale = identity();
	for (int k = 0; k < 3; k++) scale.m[k * 5] = unit_size;
	colour grey = { 0.65f, 0.65f, 0.65f, 1 };
	for (int id = 1; id <= highest; id++) {
		if (!is_shape(id) || is_child[id]) continue;
		drawing = id;
		draw_shape(id, grey, scale, 0, 0);
	}
	if (unknown_surfaces) fprintf(stderr, "%d faces of an unknown kind are missing\n", unknown_surfaces);
	return mesh_count() > 0;
}
