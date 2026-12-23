/* The curves, surfaces and faces of a STEP file as step_mesh.c has them, for what is made of them. */
#ifndef FACES_H
#define FACES_H
#include "mesh.h"

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

typedef struct {
	int degree, n, closed;
	double *knots;
} basis;

typedef struct curve {
	char kind;             /* 'l'ine, 'c'ircle or ellipse, 's'pline, 'p'olyline, 0 not known */
	mat at;
	double a, b;
	vec3 from, along;
	basis t;
	vec3 *points;
	double *weight;
} curve;

typedef struct {
	char kind;             /* 'p'lane, 'c'ylinder, 'k' cone, 'b'all, 't'orus, 's'pline, 'e'xtruded, 'r'evolved, 0 not known */
	mat at, back;
	double r, r2;          /* radius and that of the tube, or the slope of a cone */
	double around[2];      /* how far u and v go until they are back, 0: never */
	basis u, v;
	vec3 *points;
	double *weight;
	const curve *c;
	vec3 along;
	vec2 *seen_at;         /* a look at many places, to start from */
	vec3 *seen;
	int seen_n;
} surface;

typedef struct { vec2 *at; vec3 *in; int *by; int n, room, room2, room3; int winds[2]; double area; } loop;      /* by: the turn of an edge from this corner to the next, 0 for a straight one in u and v */

vec3 on_curve(const curve *c, double t);
double curve_place(const curve *c, vec3 p);
double curve_from(const curve *c);
double curve_to(const curve *c);
vec3 on_surface(const surface *s, vec2 p);

/* iges.c. A face goes there instead of into the mesh while a file is open. used[k]: the curve of turn k + 1 of an edge. */
void iges_start(void);
int iges_open(void);
void iges_face(const surface *s, const loop *loops, int count, int outer, const curve *const *used, colour c, mat place, int whole, double tolerance);
void iges_shell(void);
int iges_write(const char *path, const char *title);
#endif
