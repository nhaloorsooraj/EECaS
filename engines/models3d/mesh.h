/* What the readers of 3D models share: triangles in groups of one colour, and a triangulator for flat polygons. */
#ifndef MESH_H
#define MESH_H
#include <stddef.h>

typedef struct { double x, y, z; } vec3;
typedef struct { double m[12]; } mat;          /* 3 rows of 4: turned and scaled, then moved */
typedef struct { float r, g, b, a; } colour;
typedef struct { double x, y; } vec2;

static inline vec3 v3(double x, double y, double z) { vec3 v = { x, y, z }; return v; }
static inline vec3 add(vec3 a, vec3 b) { return v3(a.x + b.x, a.y + b.y, a.z + b.z); }
static inline vec3 sub(vec3 a, vec3 b) { return v3(a.x - b.x, a.y - b.y, a.z - b.z); }
static inline vec3 mul(vec3 a, double s) { return v3(a.x * s, a.y * s, a.z * s); }
static inline double dot(vec3 a, vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static inline vec3 cross(vec3 a, vec3 b) { return v3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x); }
double length(vec3 a);
vec3 unit(vec3 a);

mat identity(void);
mat times(mat a, mat b);                       /* b first, then a */
mat inverse_rigid(mat a);
vec3 put(mat a, vec3 p);
vec3 turn(mat a, vec3 p);

void *grow(void *list, int *room, int need, size_t size);

void mesh_triangle(colour c, const vec3 p[3], const vec3 n[3]);
int mesh_count(void);
int mesh_write(const char *path, double scale);

/* How bad a cut from corner a to corner b is. NULL: its length. */
typedef double (*cut_cost)(void *with, int a, int b);
/* Cuts a polygon, given by corner numbers, into triangles of corner numbers. Gives how many, out needs room for 3 * n. */
int cut_polygon(const vec2 *at, const int *ring, int n, int *out, cut_cost cost, void *with);

int read_step(const char *text, size_t size);
int read_wrl(const char *text, size_t size);
int join_step(const char *out_path, const char *base_path, const char *list_path);
#endif
