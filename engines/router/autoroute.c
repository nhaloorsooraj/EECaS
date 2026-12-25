/*
 * autoroute.c - draws the tracks of a board.
 *
 *   autoroute in.txt out.txt
 *
 * The board is a grid. Every net looks for its cheapest way (A*), and may cross others at first. Crossing gets more
 * expensive each round, so the nets move out of each other's way until none is left ("negotiated congestion", PathFinder).
 * Several nets look at the same time, each on its own processor: they do not see each other then, and meet in the next round.
 * What is still open at the end pushes others aside, and they look for another way. That stays if it leaves less open.
 * Each net has a list of track widths. It takes the widest that fits at each place, and prefers ways where that is the first.
 *
 * Input, in mm:
 *   board left_x top_y right_x bottom_y grid layers clearance edge via seconds      layers: a sum of 1 front, 2 back, 4, 8... the inner ones
 *   outline n x y ...
 *   net id count width ...                                        widest first
 *   vias family size ...                                          of the last net: outside the areas, and in each. 0: none allowed
 *   allow layers place bits                                       of the last net: which of its widths may be there. place: 0, or 1 + the area
 *   item net group layers hole terminal x y r n x y ...           a shape as in pcb_board.gd; net -1 belongs to nobody
 *   area layers clearance via width n x y ...                    other sizes in this place. width 0: no other. The last one wins
 *   families n                                                    after the areas: nets and items with other distances to each other
 *   gap layers place family place family distance                 of two families, each in its place
 *   rim layers place family distance                              to the edge of the board
 *   family f                                                      of the nets and items that follow
 *   plane net group layer n x y ...                               a filled area. Its net may end anywhere in it, others may cut it
 *   end
 * It says "at done all" now and then: the nets that are finished. When a file in.txt.stop appears, it ends with what it has.
 * Output:
 *   track net layer width x y x y
 *   via net x y
 *   left n                                                        connections without a way
 */
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <omp.h>

#define MAX_CLASS 64
#define MAX_WIDTHS 8
#define MAX_FAMILIES 64
#define FAR 1e9f
#define VIA_COST 100.0f
#define ACROSS 2.5f                                         /* times the price for a track that does not run as its layer prefers */
#define START 8
#define VIA 16                                              /* and the layer it comes from */
#define MAX_LAYERS 32
#define MAX_AREAS 255
#define HASTE 1.6f
#define PATIENCE 10                                         /* rounds without getting better */
#define LAST_PATIENCE 40                                    /* rounds of pushing aside without a gain: the rest has no way */
#define ATTEMPTS 12                                         /* with another order of the nets, if some stay open */
#define GROWTH 1.3f                                         /* of the price of crossing, each round */
#define ROOM 8.0f                                           /* mm around a connection where it looks first */
#define TRYING 6                                            /* processors that push nets aside at the end */
#define FURTHEST 1e4f                                       /* mm: numbers of a strange project can be anything */
#define MOST_CELLS 4e8                                       /* of all layers and families */
#define MEMORY 3e9f                                         /* bytes for the searches of all processors */

typedef struct { float x, y; } point;
typedef struct { int net, group, family, place; unsigned layers; int hole, terminal; point at; float r; int n; point *p; } item;
typedef struct { int node; uint8_t cls, start; } step;       /* start: begins a new track */
typedef struct {
    int id, widths, cls[MAX_WIDTHS], via;                    /* via: the class of its vias */
    int barred;                                              /* there were too many classes for it: it stays open */
    uint8_t *allow;                                          /* of each place and layer: a bit for each width. NULL: all */
    int *terms, *groups, count;                              /* grid nodes to join, and the group of each */
    point *centres;
    step *path; int steps, room;
    int left, version, plane;                                 /* plane: its largest area, or -1 */
    float size, box[4];
} net;

static float left_x, top_y, right_x, bottom_y, grid, clearance, edge, via_size, seconds;
static unsigned layers, bits[MAX_LAYERS];                    /* of each layer, from the front to the back */
static int L, W, H, N;                                       /* N cells per layer. node = layer * N + cell */
static point *outline; static int corners;
static item *items; static int item_count;
static net *nets; static int net_count;
typedef struct { int net, group; unsigned layer; int n; point *p; float size; } plane;
static plane *planes; static int plane_count;
static float half[MAX_CLASS]; static int classes;            /* class 0 is the via. A class is a width in a family */
static int family[MAX_CLASS];
static float *via_half[MAX_CLASS];                           /* of vias: half their size in each place, 0 where none may be. NULL for tracks */
typedef struct { unsigned layers; float clearance, via, width; int n, cls; point *p; } area;
static area areas[MAX_AREAS]; static int area_count;
static uint8_t *zone;                                        /* of each node: 1 + its area, 0 for none. NULL when there are no areas */
static int families = 1, states;                             /* states: families times places */
static float *gaps, *rims;                                   /* of each layer and two states, and of each layer and state. NULL: all alike */
static float most_gap[MAX_FAMILIES][MAX_FAMILIES], most_half[MAX_CLASS]; static int uneven;      /* uneven: the distance depends on the place */
static int only[MAX_CLASS];                                  /* 1 + the area that a class is for */
typedef struct {                                             /* all that a search asks about a place, side by side: this is what makes it fast */
    float near1, near2; int owner;                           /* nearest copper, its net, and the nearest of any other net */
    float history;
    uint16_t plane;                                          /* 1 + the filled area here, 0 where there is none */
} place;
static place *map;                                           /* the distances are there once for each family, the rest only for the first */
typedef struct { float cost; int seen; uint8_t from, klass; } mark;
typedef struct { float f; int node; } entry;
typedef struct {                                             /* one that looks for ways: each processor has its own */
    mark *marks; int id;                                     /* of this search */
    uint64_t *shade;                                         /* what is too close to one net: a bit for each class */
    int8_t *change;                                          /* what it tries for itself, on top of `used`. NULL: nothing */
    uint8_t *goal, *joined;                                  /* joined: areas that the net has reached */
    entry *heap; int size, room;
    int gi0, gj0, gi1, gj1;                                  /* box around the goals */
    int wi0, wj0, wi1, wj1;                                  /* where it may go */
    int near;                                                /* gives up when there is no way nearby */
    float haste;                                             /* 1: the shortest way. More: finds one sooner */
} seeker;
static seeker *seekers; static int workers, trying;
static uint8_t *no_via;
static uint16_t *used;                                       /* how many track cells are too close: classes in a row for each node */
static const int DX[8] = { 1, 1, 0, -1, -1, -1, 0, 1 }, DY[8] = { 0, 1, 1, 1, 0, -1, -1, -1 };

static void *need(size_t n, size_t size) {
    void *p = calloc(n ? n : 1, size);
    if (!p) { fprintf(stderr, "Out of memory\n"); exit(2); }
    return p;
}

/* ---- Distances ---- */
static float to_segment(float x, float y, point a, point b) {
    float dx = b.x - a.x, dy = b.y - a.y, l = dx * dx + dy * dy, t = l > 0 ? ((x - a.x) * dx + (y - a.y) * dy) / l : 0;
    t = t < 0 ? 0 : t > 1 ? 1 : t;
    return hypotf(x - a.x - t * dx, y - a.y - t * dy);
}
static int inside(float x, float y, const point *p, int n) {
    int in = 0;
    for (int i = 0, j = n - 1; i < n; j = i++)
        if ((p[i].y > y) != (p[j].y > y) && x < (p[j].x - p[i].x) * (y - p[i].y) / (p[j].y - p[i].y) + p[i].x) in = !in;
    return in;
}
static float to_item(const item *t, float x, float y) {
    float best = FAR;
    if (t->n > 2 && inside(x, y, t->p, t->n)) return -t->r;
    for (int i = 0; i < t->n; i++) best = fminf(best, to_segment(x, y, t->p[i], t->p[(i + 1) % t->n]));
    return best - t->r;
}
static float cx(int c) { return left_x + (c % W) * grid; }
static float cy(int c) { return top_y + (c / W) * grid; }
static int cell_at(float x, float y) {
    int i = (int)lroundf((x - left_x) / grid), j = (int)lroundf((y - top_y) / grid);
    return i < 0 || j < 0 || i >= W || j >= H ? -1 : j * W + i;
}

/* Two things keep the distance of an area only if both are in it. */
static inline int zone_at(int node) { return zone ? zone[node] : 0; }
static inline float usual(int z, int other) { return z && z == other ? areas[z - 1].clearance : clearance; }
static inline float space(int l, int z, int f, int other, int g) { return gaps ? gaps[(l * (size_t)states + z * families + f) * states + other * families + g] : usual(z, other); }
static inline float half_at(int cls, int z) { return via_half[cls] ? via_half[cls][z] : half[cls]; }
/* What `near1` is compared with. */
static inline float moved(float d, float least, int z) { float want = usual(z, z); return least == want ? d : d - least + want; }

static void put_fixed(place *at, float d, int who) {
    if (who == at->owner && who != -1) { if (d < at->near1) at->near1 = d; return; }
    if (d < at->near1) { at->near2 = at->near1; at->near1 = d; at->owner = who; }
    else if (d < at->near2) at->near2 = d;
}

static void draw_fixed(void) {
    float reach = clearance + 0.1f, widest_half = 0, widest_gap = 0;
    size_t all = L * (size_t)N;
    for (int c = 0; c < classes; c++) widest_half = fmaxf(widest_half, most_half[c]);
    for (int f = 0; f < families; f++) for (int g = 0; g < families; g++) widest_gap = fmaxf(widest_gap, most_gap[f][g]);
    reach = fmaxf(reach, widest_half + widest_gap + 0.1f);
    for (size_t i = 0; i < all * families; i++) { map[i].near1 = map[i].near2 = FAR; map[i].owner = -2; }
    for (int k = 0; k < item_count; k++) {
        item *t = &items[k];
        int own = cell_at(t->at.x, t->at.y);
        float ax = FAR, ay = FAR, bx = -FAR, by = -FAR;
        for (int i = 0; i < t->n; i++) { ax = fminf(ax, t->p[i].x); ay = fminf(ay, t->p[i].y); bx = fmaxf(bx, t->p[i].x); by = fmaxf(by, t->p[i].y); }
        int i0 = (int)fmaxf(0, (ax - t->r - reach - left_x) / grid), i1 = (int)fminf(W - 1, (bx + t->r + reach - left_x) / grid + 1);
        int j0 = (int)fmaxf(0, (ay - t->r - reach - top_y) / grid), j1 = (int)fminf(H - 1, (by + t->r + reach - top_y) / grid + 1);
        for (int j = j0; j <= j1; j++) for (int i = i0; i <= i1; i++) {
            int c = j * W + i;
            float d = to_item(t, cx(c), cy(c));
            if (d > reach) continue;
            for (int l = 0; l < L; l++) if (t->layers & bits[l] || t->hole) {
                int z = zone_at(l * N + c), other = t->place > 0 ? (areas[t->place - 1].layers & bits[l] ? t->place : 0) : own < 0 || !t->place ? 0 : zone_at(l * N + own);
                for (int f = 0; f < families; f++) put_fixed(&map[f * all + l * N + c], moved(d, space(l, z, f, other, t->family), z), t->net);
            }
            for (int v = 0; v < classes; v++) if (via_half[v] && d < half_at(v, zone_at(c)) + 0.05f) no_via[c] = 1;
        }
    }
    for (int c = 0; c < N; c++) {
        float d = FAR;
        int out = !inside(cx(c), cy(c), outline, corners);
        if (!out) for (int i = 0; i < corners; i++) d = fminf(d, to_segment(cx(c), cy(c), outline[i], outline[(i + 1) % corners]));
        for (int l = 0; l < L; l++) for (int f = 0; f < families; f++) {
            int z = zone_at(l * N + c);
            float far = out ? -1 : d - (rims ? rims[l * states + z * families + f] : edge) + clearance;
            if (far < reach) put_fixed(&map[f * all + l * N + c], moved(far, clearance, z), -1);
        }
    }
}

static inline int fits(int node, int cls, int who) {
    const place *at = map + family[cls] * (L * (size_t)N) + node;
    float d = at->owner == who ? at->near2 : at->near1;
    if (!zone) return half[cls] > 0 && d >= half[cls] + clearance + 0.005f;
    int z = zone[node];
    if (via_half[cls] && via_half[cls][z] <= 0) return 0;
    return (!only[cls] || only[cls] == z) && d >= half_at(cls, z) + usual(z, z) + 0.005f;
}

/* A via goes through all layers. */
static int via_fits(int c, const net *n) {
    for (int l = 0; l < L; l++) if (!fits(l * N + c, n->via, n->id)) return 0;
    return 1;
}
/* Others may write their ways at the same time. */
static inline int taken(const seeker *w, size_t at) {
    uint16_t n;
    #pragma omp atomic read
    n = used[at];
    return w && w->change ? n + w->change[at] != 0 : n != 0;
}
static int via_busy(const seeker *w, const net *n, int c) {
    for (int l = 0; l < L; l++) if (taken(w, (l * (size_t)N + c) * classes + n->via)) return 1;
    return 0;
}

/* ---- What the routed tracks take ---- */
/* With areas each place has its own distance: the largest circle, and which of its places are really too close. */
static float widest(float radius, int f, int k) { return (radius + most_gap[f][family[k]] + most_half[k] + 0.005f) / grid; }
static inline int too_close(int l, int z, int f, int other, float radius, int k, int far2) {
    float r = (radius + space(l, z, f, other, family[k]) + half_at(k, other) + 0.005f) / grid;
    return far2 <= r * r;
}
/* On a map of one's own: the places where others would be too close to it. */
static void shade_disc(uint64_t *shade, int node, float radius, int f, int on) {
    int l = node / N, c = node % N, ci = c % W, cj = c / W, z = zone_at(node);
    for (int k = 0; k < classes; k++) {
        float r = widest(radius, f, k);
        int reach = (int)r;
        for (int j = -reach; j <= reach; j++) {
            if (cj + j < 0 || cj + j >= H) continue;
            int w = (int)sqrtf(r * r - j * j), a = ci - w < 0 ? 0 : ci - w, b = ci + w >= W ? W - 1 : ci + w;
            uint64_t *row = shade + l * (size_t)N + (cj + j) * W;
            for (int i = a; i <= b; i++) if (!uneven || too_close(l, z, f, zone_at(l * N + (cj + j) * W + i), radius, k, (i - ci) * (i - ci) + j * j)) row[i] = on ? row[i] | 1ull << k : 0;
        }
    }
}
static void stamp_disc(int8_t *change, int node, float radius, int f, int by) {
    int l = node / N, c = node % N, ci = c % W, cj = c / W, z = zone_at(node);
    for (int k = 0; k < classes; k++) {
        float r = widest(radius, f, k);
        int reach = (int)r;
        for (int j = -reach; j <= reach; j++) {
            if (cj + j < 0 || cj + j >= H) continue;
            int w = (int)sqrtf(r * r - j * j), a = ci - w < 0 ? 0 : ci - w, b = ci + w >= W ? W - 1 : ci + w;
            size_t line = l * (size_t)N + (cj + j) * W, first = line * classes + k;
            if (change) { for (int i = a; i <= b; i++) if (!uneven || too_close(l, z, f, zone_at((int)line + i), radius, k, (i - ci) * (i - ci) + j * j)) change[first + i * classes] += by; continue; }
            uint16_t *row = used + first;
            for (int i = a; i <= b; i++) {
                if (uneven && !too_close(l, z, f, zone_at((int)line + i), radius, k, (i - ci) * (i - ci) + j * j)) continue;
                uint16_t n = (uint16_t)(row[i * classes] + by);       /* only one writes at a time */
                #pragma omp atomic write
                row[i * classes] = n;
            }
        }
    }
}
static void stamp_on(int8_t *change, const net *n, int by) {
    for (int i = 0; i < n->steps; i++) {
        const step *s = &n->path[i];
        stamp_disc(change, s->node, half[s->cls], family[s->cls], by);
        if (!s->start && i && s->node / N != s[-1].node / N) for (int l = 0; l < L; l++) stamp_disc(change, l * N + s->node % N, half_at(n->via, zone_at(l * N + s->node % N)), family[n->via], by);
    }
}
static void stamp(const net *n, int by) { stamp_on(NULL, n, by); }

static void shade(uint64_t *map_, const net *n, int on) {
    for (int i = 0; i < n->steps; i++) {
        const step *s = &n->path[i];
        shade_disc(map_, s->node, half[s->cls], family[s->cls], on);
        if (!s->start && i && s->node / N != s[-1].node / N) for (int l = 0; l < L; l++) shade_disc(map_, l * N + s->node % N, half_at(n->via, zone_at(l * N + s->node % N)), family[n->via], on);
    }
}
static int in_shade(const uint64_t *map_, const net *n) {
    for (int i = 0; i < n->steps; i++) {
        const step *s = &n->path[i];
        if (map_[s->node] >> s->cls & 1) return 1;
        if (!s->start && s->node / N != s[-1].node / N) for (int l = 0; l < L; l++) if (map_[l * (size_t)N + s->node % N] >> n->via & 1) return 1;
    }
    return 0;
}

/* ---- Search ---- */
static void push(seeker *w, float f, int node) {
    if (w->size == w->room) { w->room = w->room ? w->room * 2 : 1 << 16; w->heap = realloc(w->heap, w->room * sizeof *w->heap); if (!w->heap) exit(2); }
    entry *heap = w->heap;
    int i = w->size++;
    while (i && heap[(i - 1) / 2].f > f) { heap[i] = heap[(i - 1) / 2]; i = (i - 1) / 2; }
    heap[i] = (entry){ f, node };
}
static int pop(seeker *w) {
    entry *heap = w->heap;
    int top = heap[0].node;
    entry last = heap[--w->size];
    int i = 0, k;
    while ((k = 2 * i + 1) < w->size) {
        if (k + 1 < w->size && heap[k + 1].f < heap[k].f) k++;
        if (heap[k].f >= last.f) break;
        heap[i] = heap[k]; i = k;
    }
    heap[i] = last;
    return top;
}

static float guess(const seeker *w, int node) {
    int c = node % N, i = c % W, j = c / W;
    int dx = i < w->gi0 ? w->gi0 - i : i > w->gi1 ? i - w->gi1 : 0, dy = j < w->gj0 ? w->gj0 - j : j > w->gj1 ? j - w->gj1 : 0;
    return w->haste * (10.0f * (dx > dy ? dx : dy) + 4.142f * (dx < dy ? dx : dy));
}

/* A rule can ask for other widths on a layer or in an area. */
static inline int allowed(const net *n, int node, int k) { return !n->barred && (!n->allow || n->allow[zone_at(node) * L + node / N] >> k & 1); }

/* Cost factor of a cell for this net, 0 if it cannot be used. `pressure` 0: other tracks are walls. */
static float enter(const seeker *w, const net *n, int node, float pressure, uint8_t *cls) {
    int last = -1;
    for (int k = 0; k < n->widths; k++) {
        if (!allowed(n, node, k) || !fits(node, n->cls[k], n->id)) continue;
        last = k;
        if (taken(w, node * (size_t)classes + n->cls[k])) continue;
        *cls = n->cls[k];
        return 1 + (n->widths > 1 ? 1.5f * k / (n->widths - 1) : 0) + (pressure ? map[node].history * 0.3f : 0);
    }
    if (last < 0 || !pressure) return 0;
    *cls = n->cls[last];
    return 2.5f + pressure * (1 + map[node].history);
}

/* Large boards: a search ends when its time is over, and its net stays open. */
static double begin;
static float until;                                          /* seconds from the start */
static char stop_file[1024]; static int stopped;
static float now(void) { return (float)(omp_get_wtime() - begin); }
static int late(float limit) {
    static float asked = -1;
    #pragma omp critical(ask)
    if (!stopped && now() - asked > 0.3f) {
        asked = now();
        FILE *f = fopen(stop_file, "r");
        if (f) { fclose(f); stopped = 1; seconds = now(); until = fminf(until, seconds); }
    }
    return now() > limit;
}

static void add_step(net *n, step s) {
    if (n->steps == n->room) { n->room = n->room ? n->room * 2 : 256; n->path = realloc(n->path, n->room * sizeof *n->path); if (!n->path) exit(2); }
    n->path[n->steps++] = s;
}

static void seed(seeker *w, const net *n, int node, float pressure) {
    uint8_t cls;
    mark *m = &w->marks[node];
    if (m->seen == w->id || enter(w, n, node, pressure, &cls) == 0) return;
    *m = (mark){ 0, w->id, START, cls };
    push(w, guess(w, node), node);
}

static int spread(seeker *w, const net *n, float pressure);

/* From the piece `tree` to any other, or with `to` only to that one. Returns the node reached, or -1. */
static int search(seeker *w, const net *n, const int *piece, int own, int tree, int to, float pressure) {
    /* It heads for the nearest piece, but takes any that it meets. */
    int aim = to, best = 1 << 30, from = -1;
    for (int a = 0; a < n->count; a++) if (piece[a] == tree) for (int b = 0; b < n->count; b++) {
        if (piece[b] == tree || (to >= 0 && piece[b] != to)) continue;
        int c = n->terms[a] % N, d = n->terms[b] % N, far = abs(c % W - d % W) + abs(c / W - d / W);
        if (far < best) { best = far; aim = piece[b]; from = c; }
    }
    w->gi0 = w->gj0 = 1 << 30; w->gi1 = w->gj1 = -1;
    for (int k = 0, s = -1; k < n->count + n->steps; k++) {
        int i = k - n->count, node = i < 0 ? n->terms[k] : n->path[i].node;
        if (i >= 0 && n->path[i].start) s++;
        int in = piece[i < 0 ? k : n->count + own + s];
        if (in == tree || (to >= 0 && in != to)) continue;
        w->goal[node] = 1;
        if (in != aim) continue;
        int c = node % N, a = c % W, b = c / W;
        if (a < w->gi0) w->gi0 = a;
        if (a > w->gi1) w->gi1 = a;
        if (b < w->gj0) w->gj0 = b;
        if (b > w->gj1) w->gj1 = b;
    }
    for (int i = 0, k = 0; i < plane_count; i++) if (planes[i].net == n->id) { w->joined[i] = to >= 0 && piece[n->count + k] == to; k++; }
    if (n->plane >= 0) { w->gi0 = w->gj0 = 0; w->gi1 = W; w->gj1 = H; }  /* an area may be anywhere */
    int found = -1, whole = n->plane >= 0 || from < 0, room = (int)(ROOM / grid);
    for (int turn = whole; turn < (w->near ? 1 + whole : 2) && found < 0; turn++) {
        w->id++; w->size = 0;
        w->wi0 = w->wj0 = 0; w->wi1 = W - 1; w->wj1 = H - 1;
        if (!turn) {
            w->wi0 = (int)fmaxf(0, fminf(w->gi0, from % W) - room); w->wi1 = (int)fminf(W - 1, fmaxf(w->gi1, from % W) + room);
            w->wj0 = (int)fmaxf(0, fminf(w->gj0, from / W) - room); w->wj1 = (int)fminf(H - 1, fmaxf(w->gj1, from / W) + room);
        }
        for (int k = 0, s = -1; k < n->count + n->steps; k++) {
            int i = k - n->count;
            if (i >= 0 && n->path[i].start) s++;
            if (piece[i < 0 ? k : n->count + own + s] == tree) seed(w, n, i < 0 ? n->terms[k] : n->path[i].node, pressure);
        }
        found = spread(w, n, pressure);
    }
    for (int i = 0; i < n->count; i++) w->goal[n->terms[i]] = 0;
    for (int i = 0; i < n->steps; i++) w->goal[n->path[i].node] = 0;
    return found;
}

static int spread(seeker *w, const net *n, float pressure) {
    mark *marks = w->marks;
    const int id = w->id;
    for (unsigned turn = 0; w->size; turn++) {
        if (turn % 4096 == 0 && late(until)) break;
        int u = pop(w);
        mark *at = &marks[u];
        if (at->seen == -id) continue;                       /* done with: a hasty search would come back again and again */
        at->seen = -id;
        if (w->goal[u] || (map[u].plane && w->joined[map[u].plane - 1])) return u;
        int l = u / N, c = u % N, i = c % W, j = c / W;
        for (int d = 0; d < 8; d++) {
            int a = i + DX[d], b = j + DY[d];
            if (a < w->wi0 || b < w->wj0 || a > w->wi1 || b > w->wj1) continue;
            float bend = 0;
            if (at->from < 8) {
                int turn = abs(d - at->from); if (turn > 4) turn = 8 - turn;
                if (turn > 2) continue;
                bend = turn == 1 ? 6 : turn == 2 ? 40 : 0;
            }
            int v = l * N + b * W + a; uint8_t cls;
            if (marks[v].seen == -id) continue;
            float k = enter(w, n, v, pressure, &cls);
            if (k == 0) continue;
            if (L > 1 && (l & 1 ? d % 4 == 0 : d % 4 == 2)) k *= ACROSS;     /* front rather across, the next one rather along */
            float g = at->cost + (d & 1 ? 14.142f : 10.0f) * k + bend;
            if (marks[v].seen == id && g >= marks[v].cost - 0.001f) continue;
            marks[v] = (mark){ g, id, d, cls };
            push(w, g + guess(w, v), v);
        }
        if (L < 2 || at->from >= VIA || no_via[c] || !via_fits(c, n)) continue;
        int busy = via_busy(w, n, c);
        if (busy && !pressure) continue;
        for (int m = 0; m < L; m++) {
            int v = m * N + c; uint8_t cls;
            if (m == l || marks[v].seen == -id || enter(w, n, v, pressure, &cls) == 0) continue;
            float g = at->cost + VIA_COST + (busy ? 10 * pressure * (2 + map[u].history + map[v].history) : 0);
            if (marks[v].seen == id && g >= marks[v].cost - 0.001f) continue;
            marks[v] = (mark){ g, id, VIA + l, cls };
            push(w, g + guess(w, v), v);
        }
    }
    return -1;
}

static void add_way(const seeker *w, net *n, int at) {
    int begin = n->steps;
    for (int u = at;;) {
        const mark *m = &w->marks[u];
        add_step(n, (step){ u, m->klass, 0 });
        if (m->from == START) break;
        u = m->from >= VIA ? (m->from - VIA) * N + u % N : u - DX[m->from] - DY[m->from] * W;
    }
    n->path[begin].start = 1;
}

static int root(int *up, int i) { while (up[i] != i) i = up[i] = up[up[i]]; return i; }

/* Joins what is apart. The tracks that the net still has stay. */
static void route(seeker *w, net *n, float pressure) {
    int own = 0, ways = 0;
    for (int i = 0; i < plane_count; i++) own += planes[i].net == n->id;
    for (int i = 0; i < n->steps; i++) ways += n->path[i].start;
    /* Terminals, areas and ways, in this order. Each new way takes one more, and joins two pieces. */
    int room = 2 * (n->count + own + ways) + 1;
    int *up = need(room, sizeof *up), *piece = need(room, sizeof *piece), *group = need(room, sizeof *group);
    uint8_t *lost = need(room, 1);
    int all = n->count + own + ways, big = -1;
    for (int i = 0; i < room; i++) up[i] = i;
    for (int i = 0; i < n->count; i++) group[i] = n->groups[i];
    for (int i = 0, k = n->count; i < plane_count; i++) if (planes[i].net == n->id) { if (i == n->plane) big = k; w->joined[i] = 0; group[k++] = planes[i].group; }
    for (int i = 0; i < n->count + own; i++) for (int k = 0; k < i; k++) if (group[i] == group[k]) { up[root(up, i)] = root(up, k); break; }
    for (int i = 0, s = -1; i < n->steps; i++) {
        s += n->path[i].start;
        if (!n->path[i].start && i + 1 < n->steps && !n->path[i + 1].start) continue;       /* only the ends join something */
        int node = n->path[i].node, me = n->count + own + s, area = map[node].plane - 1;
        for (int k = 0; k < n->count; k++) if (n->terms[k] == node) up[root(up, me)] = root(up, k);
        for (int k = 0, t = -1; k < n->steps; k++) { t += n->path[k].start; if (t != s && n->path[k].node == node) up[root(up, me)] = root(up, n->count + own + t); }
        if (area >= 0 && planes[area].net == n->id) for (int j = 0, k = n->count; j < plane_count; j++) if (planes[j].net == n->id) { if (j == area) up[root(up, me)] = root(up, k); k++; }
    }
    n->left = 0;
    int tree = -1;
    for (;;) {
        for (int i = 0; i < all; i++) piece[i] = root(up, i);
        int hub = big >= 0 ? piece[big] : -1, next = -1, more = 0;
        if (hub < 0 && tree >= 0 && !lost[piece[tree]]) next = piece[tree];
        for (int i = 0; i < n->count; i++) if (!lost[piece[i]] && piece[i] != hub) { if (next < 0) next = piece[i]; more += piece[i] != next; }
        if (next < 0 || (hub < 0 && !more)) break;
        int at = search(w, n, piece, own, next, hub, pressure);
        if (at < 0) { lost[next] = 1; n->left++; tree = -1; continue; }
        int area = map[at].plane - 1, to = -1;
        for (int k = 0; k < n->count && to < 0; k++) if (n->terms[k] == at && piece[k] != next) to = k;
        for (int k = 0, t = -1; k < n->steps && to < 0; k++) { t += n->path[k].start; if (n->path[k].node == at && piece[n->count + own + t] != next) to = n->count + own + t; }
        if (to < 0 && area >= 0) to = big;
        add_way(w, n, at);
        up[root(up, all)] = root(up, to);                    /* the new way */
        up[root(up, next)] = root(up, to);
        tree = all++;
    }
    for (int i = 0; i < plane_count; i++) w->joined[i] = 0;
    free(up); free(piece); free(group); free(lost);
}

/* Takes out the ways that cross others. Returns how many. */
static int drop_crossing(const seeker *w, net *n, int remember) {
    int out = 0, dropped = 0;
    for (int i = 0; i < n->steps;) {
        int j = i, hit = 0;
        do {
            const step *s = &n->path[j];
            int here = taken(w, s->node * (size_t)classes + s->cls);
            if (!s->start && s->node / N != s[-1].node / N) here |= via_busy(w, n, s->node % N);
            if (here && remember) map[s->node].history += 1;
            hit |= here;
            j++;
        } while (j < n->steps && !n->path[j].start);
        if (hit) dropped++;
        else { memmove(n->path + out, n->path + i, (j - i) * sizeof *n->path); out += j - i; }
        i = j;
    }
    n->steps = out;
    return dropped;
}

/* ---- Input and output ---- */
static int class_of(float width, int f) {
    int next = -1;
    for (int i = 1; i < classes; i++) if (family[i] == f && !via_half[i]) {
        if (fabsf(half[i] * 2 - width) < 1e-4f) return i;
        if (half[i] * 2 > width && (next < 0 || half[i] < half[next])) next = i;
    }
    if (classes == MAX_CLASS) return next;
    half[classes] = width / 2;
    family[classes] = f;
    return classes++;
}
static int via_class(const float *size, int f) {
    int places = area_count + 1;
    for (int i = 0; i < classes; i++) if (family[i] == f && via_half[i] && !memcmp(via_half[i], size, places * sizeof *size)) return i;
    if (classes == MAX_CLASS) return -1;
    via_half[classes] = need(places, sizeof *size);
    memcpy(via_half[classes], size, places * sizeof *size);
    half[classes] = size[0];
    family[classes] = f;
    return classes++;
}
static void default_vias(void) {
    if (via_half[0]) return;
    via_half[0] = need(area_count + 1, sizeof **via_half);
    for (int z = 0; z <= area_count; z++) via_half[0][z] = (z ? areas[z - 1].via : via_size) / 2;
}
/* What the searches ask for all the time, once everything is read. */
static void find_most(void) {
    default_vias();
    states = families * (area_count + 1);
    for (int k = 0; k < classes; k++) { most_half[k] = half[k]; for (int z = 0; via_half[k] && z <= area_count; z++) most_half[k] = fmaxf(most_half[k], via_half[k][z]); }
    uneven = area_count > 0;
    for (int f = 0; f < families; f++) for (int g = 0; g < families; g++) {
        most_gap[f][g] = 0;
        for (int l = 0; l < L; l++) for (int a = 0; a <= area_count; a++) for (int b = 0; b <= area_count; b++) most_gap[f][g] = fmaxf(most_gap[f][g], space(l, a, f, b, g));
        for (int l = 1; l < L; l++) if (space(l, 0, f, 0, g) != space(0, 0, f, 0, g)) uneven = 1;
    }
}

/* In an area a net may also be as thin as the area says. */
static void add_area_widths(void) {
    if (gaps) return;                                        /* each net says itself what it may */
    for (int i = 0; i < area_count; i++) {
        if (areas[i].width <= 0 || classes == MAX_CLASS) continue;
        half[classes] = areas[i].width / 2;
        only[classes] = i + 1;
        for (int k = 0; k < net_count; k++) {
            net *n = &nets[k];
            if (n->widths < MAX_WIDTHS && areas[i].width < half[n->cls[n->widths - 1]] * 2 - 1e-4f) n->cls[n->widths++] = (uint8_t)classes;
        }
        classes++;
    }
}

static void draw_areas(void) {
    if (!area_count) return;
    zone = need(L * (size_t)N, 1);
    for (int i = 0; i < area_count; i++) for (int c = 0; c < N; c++) {
        if (!inside(cx(c), cy(c), areas[i].p, areas[i].n)) continue;
        for (int l = 0; l < L; l++) if (areas[i].layers & bits[l]) zone[l * (size_t)N + c] = (uint8_t)(i + 1);
    }
}

/* NaN is not sane either. */
static int sane(float v) { return v >= -FURTHEST && v <= FURTHEST; }
static int all_sane(const point *p, int n) { for (int i = 0; i < n; i++) if (!sane(p[i].x) || !sane(p[i].y)) return 0; return 1; }
static int is_sane(void) {
    if (!sane(left_x) || !sane(top_y) || !sane(right_x) || !sane(bottom_y) || !(right_x > left_x) || !(bottom_y > top_y) || !(grid >= 0.01f) || !sane(grid)) return 0;
    if (((right_x - left_x) / (double)grid + 2) * ((bottom_y - top_y) / (double)grid + 2) * L * families > MOST_CELLS) return 0;
    if (!(clearance >= 0) || !sane(clearance) || !sane(edge) || !(via_size >= 0) || !sane(via_size) || !(seconds >= 0) || !(seconds < 1e6f) || !all_sane(outline, corners)) return 0;
    for (int k = 0; k < classes; k++) { if (!(half[k] >= 0) || !sane(half[k])) return 0; for (int z = 0; via_half[k] && z <= area_count; z++) if (!(via_half[k][z] >= 0) || !sane(via_half[k][z])) return 0; }
    for (size_t i = 0; gaps && i < L * (size_t)states * states; i++) if (!(gaps[i] >= 0) || !sane(gaps[i])) return 0;
    for (size_t i = 0; rims && i < L * (size_t)states; i++) if (!sane(rims[i])) return 0;
    for (int i = 0; i < area_count; i++) if (!(areas[i].clearance >= 0) || !sane(areas[i].clearance) || !(areas[i].via >= 0) || !sane(areas[i].via) || !(areas[i].width >= 0) || !sane(areas[i].width) || !all_sane(areas[i].p, areas[i].n)) return 0;
    for (int i = 0; i < item_count; i++) if (!(items[i].r >= 0) || !sane(items[i].r) || !all_sane(&items[i].at, 1) || !all_sane(items[i].p, items[i].n)) return 0;
    for (int i = 0; i < plane_count; i++) if (!all_sane(planes[i].p, planes[i].n)) return 0;
    return 1;
}
static int read_input(FILE *f) {
    char word[32];
    int net_room = 0, item_room = 0, kin = 0, within = -1;
    classes = 1;
    while (fscanf(f, "%31s", word) == 1) {
        if (!strcmp(word, "end")) { if (corners < 3 || !L) return 0; add_area_widths(); find_most(); return is_sane(); }
        if (!strcmp(word, "board")) {
            if (L) return 0;
            if (fscanf(f, "%f%f%f%f%f%u%f%f%f%f", &left_x, &top_y, &right_x, &bottom_y, &grid, &layers, &clearance, &edge, &via_size, &seconds) != 10) return 0;
            half[0] = via_size / 2;
            for (int i = 0; i < MAX_LAYERS; i++) {           /* the back, bit 1, comes last */
                unsigned bit = i == 0 ? 1u : i == MAX_LAYERS - 1 ? 2u : 1u << (i + 1);
                if (layers & bit) bits[L++] = bit;
            }
            if (!L) return 0;
        } else if (!strcmp(word, "outline")) {
            if (fscanf(f, "%d", &corners) != 1 || corners < 3) return 0;
            outline = need(corners, sizeof *outline);
            for (int i = 0; i < corners; i++) if (fscanf(f, "%f%f", &outline[i].x, &outline[i].y) != 2) return 0;
        } else if (!strcmp(word, "net")) {
            if (net_count == net_room) { net_room = net_room ? net_room * 2 : 64; nets = realloc(nets, net_room * sizeof *nets); if (!nets) exit(2); }
            net *n = &nets[net_count++];
            memset(n, 0, sizeof *n);
            if (fscanf(f, "%d%d", &n->id, &n->widths) != 2 || n->widths < 1 || n->widths > MAX_WIDTHS) return 0;
            for (int i = 0; i < n->widths; i++) { float w; if (fscanf(f, "%f", &w) != 1) return 0; if ((n->cls[i] = class_of(w, kin)) < 0) n->cls[i] = 1, n->barred = 1; }
        } else if (!strcmp(word, "vias")) {
            float size[MAX_AREAS + 1]; int of;
            if (!net_count || fscanf(f, "%d", &of) != 1 || of < 0 || of >= families) return 0;
            for (int z = 0; z <= area_count; z++) { if (fscanf(f, "%f", &size[z]) != 1) return 0; size[z] /= 2; }
            default_vias();
            net *n = &nets[net_count - 1];
            if ((n->via = via_class(size, of)) < 0) n->via = 0, n->barred = 1;
        } else if (!strcmp(word, "allow")) {
            unsigned on, widths; int z;
            if (!net_count || !L || fscanf(f, "%u%d%u", &on, &z, &widths) != 3 || z < 0 || z > area_count) return 0;
            net *n = &nets[net_count - 1];
            if (!n->allow) { n->allow = need((area_count + 1) * L, 1); memset(n->allow, 255, (area_count + 1) * L); }
            for (int l = 0; l < L; l++) if (on & bits[l]) n->allow[z * L + l] = (uint8_t)widths;
        } else if (!strcmp(word, "families")) {
            if (gaps || !L || fscanf(f, "%d", &families) != 1 || families < 1 || families > MAX_FAMILIES) return 0;
            states = families * (area_count + 1);
            float *all = need(L * (size_t)states * states, sizeof *all);
            for (int l = 0; l < L; l++) for (int a = 0; a < states; a++) for (int b = 0; b < states; b++) all[(l * (size_t)states + a) * states + b] = usual(a / families, b / families);
            gaps = all;
            rims = need(L * (size_t)states, sizeof *rims);
            for (int i = 0; i < L * states; i++) rims[i] = edge;
        } else if (!strcmp(word, "gap")) {
            unsigned on; int a, g, b, h; float least;
            if (fscanf(f, "%u%d%d%d%d%f", &on, &a, &g, &b, &h, &least) != 6 || !gaps || a < 0 || b < 0 || g < 0 || h < 0 || a > area_count || b > area_count || g >= families || h >= families) return 0;
            a = a * families + g; b = b * families + h;
            for (int l = 0; l < L; l++) if (on & bits[l]) gaps[(l * (size_t)states + a) * states + b] = gaps[(l * (size_t)states + b) * states + a] = least;
        } else if (!strcmp(word, "rim")) {
            unsigned on; int a, g; float least;
            if (fscanf(f, "%u%d%d%f", &on, &a, &g, &least) != 4 || !rims || a < 0 || g < 0 || a > area_count || g >= families) return 0;
            for (int l = 0; l < L; l++) if (on & bits[l]) rims[l * states + a * families + g] = least;
        } else if (!strcmp(word, "family")) {
            if (fscanf(f, "%d", &kin) != 1 || kin < 0 || kin >= families) return 0;
        } else if (!strcmp(word, "within")) {               /* the place of the next items: 0 for none, -1 for the one of their middle */
            if (fscanf(f, "%d", &within) != 1 || within < -1 || within > area_count) return 0;
        } else if (!strcmp(word, "item")) {
            if (item_count == item_room) { item_room = item_room ? item_room * 2 : 256; items = realloc(items, item_room * sizeof *items); if (!items) exit(2); }
            item *t = &items[item_count++];
            t->family = kin; t->place = within;
            if (fscanf(f, "%d%d%u%d%d%f%f%f%d", &t->net, &t->group, &t->layers, &t->hole, &t->terminal, &t->at.x, &t->at.y, &t->r, &t->n) != 9 || t->n < 1) return 0;
            t->p = need(t->n, sizeof *t->p);
            for (int i = 0; i < t->n; i++) if (fscanf(f, "%f%f", &t->p[i].x, &t->p[i].y) != 2) return 0;
        } else if (!strcmp(word, "area")) {
            if (area_count == MAX_AREAS || gaps || via_half[0]) return 0;      /* they come first */
            area *t = &areas[area_count++];
            if (fscanf(f, "%u%f%f%f%d", &t->layers, &t->clearance, &t->via, &t->width, &t->n) != 5 || t->n < 3) return 0;
            t->p = need(t->n, sizeof *t->p);
            for (int i = 0; i < t->n; i++) if (fscanf(f, "%f%f", &t->p[i].x, &t->p[i].y) != 2) return 0;
        } else if (!strcmp(word, "plane")) {
            planes = realloc(planes, (plane_count + 1) * sizeof *planes); if (!planes) exit(2);
            plane *t = &planes[plane_count++];
            if (fscanf(f, "%d%d%u%d", &t->net, &t->group, &t->layer, &t->n) != 4 || t->n < 3) return 0;
            t->p = need(t->n, sizeof *t->p); t->size = 0;
            for (int i = 0; i < t->n; i++) if (fscanf(f, "%f%f", &t->p[i].x, &t->p[i].y) != 2) return 0;
        } else return 0;
    }
    return 0;
}

static void add_terminal(net *n, int node, int group, point centre) {
    n->terms = realloc(n->terms, (n->count + 1) * sizeof *n->terms);
    n->groups = realloc(n->groups, (n->count + 1) * sizeof *n->groups);
    n->centres = realloc(n->centres, (n->count + 1) * sizeof *n->centres);
    if (!n->terms || !n->groups || !n->centres) exit(2);
    n->terms[n->count] = node; n->groups[n->count] = group; n->centres[n->count++] = centre;
}

static void find_terminals(void) {
    for (int k = 0; k < item_count; k++) {
        item *t = &items[k];
        if (!t->terminal) continue;
        for (int i = 0; i < net_count; i++) {
            net *n = &nets[i];
            if (n->id != t->net) continue;
            for (int e = 0; e < (t->terminal == 2 ? t->n : 1); e++) {      /* 2: the ends of a track */
                point at = t->terminal == 2 ? t->p[e] : t->at;
                int c = cell_at(at.x, at.y);
                if (c >= 0) for (int l = 0; l < L; l++) if (t->layers & bits[l]) add_terminal(n, l * N + c, t->group, at);
            }
        }
    }
    for (int i = 0; i < net_count; i++) {
        net *n = &nets[i];
        float ax = FAR, ay = FAR, bx = -FAR, by = -FAR;
        for (int k = 0; k < n->count; k++) { ax = fminf(ax, n->centres[k].x); ay = fminf(ay, n->centres[k].y); bx = fmaxf(bx, n->centres[k].x); by = fmaxf(by, n->centres[k].y); }
        n->size = bx - ax + by - ay;
        n->box[0] = ax; n->box[1] = ay; n->box[2] = bx; n->box[3] = by;
    }
}
/* Row by row: where the edges of the area cross the row it begins and ends. */
static int by_x(const void *a, const void *b) { float d = *(const float *)a - *(const float *)b; return d < 0 ? -1 : d > 0; }
static void draw_planes(void) {
    for (int i = 0; i < net_count; i++) nets[i].plane = -1;
    for (int k = 0; k < plane_count && k < 65535; k++) {
        plane *t = &planes[k];
        float *x = need(t->n, sizeof *x);
        for (int l = 0; l < L; l++) if (bits[l] == t->layer) for (int j = 0; j < H; j++) {
            float y = top_y + j * grid; int count = 0;
            for (int a = 0, b = t->n - 1; a < t->n; b = a++)
                if ((t->p[a].y > y) != (t->p[b].y > y)) x[count++] = (t->p[b].x - t->p[a].x) * (y - t->p[a].y) / (t->p[b].y - t->p[a].y) + t->p[a].x;
            qsort(x, count, sizeof *x, by_x);
            for (int c = 0; c + 1 < count; c += 2) {
                int from_i = (int)fmaxf(0, ceilf((x[c] - left_x) / grid)), to_i = (int)fminf(W - 1, floorf((x[c + 1] - left_x) / grid));
                for (int i = from_i; i <= to_i; i++) { map[l * N + j * W + i].plane = (uint16_t)(k + 1); t->size++; }
            }
        }
        free(x);
        for (int i = 0; i < net_count; i++) if (nets[i].id == t->net && (nets[i].plane < 0 || t->size > planes[nets[i].plane].size)) nets[i].plane = k;
    }
}
static int shorter(const void *a, const void *b) { float d = ((const net *)a)->size - ((const net *)b)->size; return d < 0 ? -1 : d > 0; }

/* Where a wide piece is very short, it stays narrow: that looks calmer. */
static int all_may(const net *n, int from, int to, int cls) {
    int k = 0;
    while (k < n->widths && n->cls[k] != cls) k++;
    for (int i = from; i < to; i++) if (k == n->widths || !allowed(n, n->path[i].node, k)) return 0;
    return 1;
}
static void calm(net *n) {
    int least = (int)(1.0f / grid);
    for (int i = 0; i < n->steps;) {
        int j = i + 1;
        while (j < n->steps && !n->path[j].start && n->path[j].node / N == n->path[i].node / N && n->path[j].cls == n->path[i].cls) j++;
        float before = !n->path[i].start && i && n->path[i - 1].node / N == n->path[i].node / N ? half[n->path[i - 1].cls] : FAR;
        float after = j < n->steps && !n->path[j].start && n->path[j].node / N == n->path[i].node / N ? half[n->path[j].cls] : FAR;
        float own = half[n->path[i].cls];
        if (j - i < least && before < own && all_may(n, i, j, n->path[i - 1].cls)) { for (int k = i; k < j; k++) n->path[k].cls = n->path[i - 1].cls; }
        else if (j - i < least && after < own && all_may(n, i, j, n->path[j].cls)) { for (int k = i; k < j; k++) n->path[k].cls = n->path[j].cls; }
        i = j;
    }
}

static void write_track(FILE *f, const net *n, int node, int cls, float ax, float ay, float bx, float by) {
    if (hypotf(ax - bx, ay - by) > 1e-4f) fprintf(f, "track %d %u %.3f %.4f %.4f %.4f %.4f\n", n->id, bits[node / N], half[cls] * 2, ax, ay, bx, by);
}

static void write_net(FILE *f, net *n) {
    calm(n);
    for (int i = 0; i < n->steps; i++) {
        step *s = &n->path[i];
        int c = s->node % N;
        int last = i + 1 == n->steps || n->path[i + 1].start;
        if (s->start || last)                                /* from the grid to the middle of the pad */
            for (int k = 0; k < n->count; k++) if (n->terms[k] == s->node) { write_track(f, n, s->node, s->cls, n->centres[k].x, n->centres[k].y, cx(c), cy(c)); break; }
        if (last) continue;
        step *b = s + 1;
        if (b->node / N != s->node / N) { fprintf(f, "via %d %.4f %.4f\n", n->id, cx(c), cy(c)); continue; }
        int d = b->node - s->node, j = i + 1;
        uint8_t cls = half[b->cls] < half[s->cls] ? b->cls : s->cls;
        while (j + 1 < n->steps && !n->path[j + 1].start && n->path[j + 1].node - n->path[j].node == d && n->path[j + 1].cls == cls && n->path[j].cls == cls
            && (!gaps || zone_at(n->path[j + 1].node) == zone_at(s->node))) j++;      /* a track that crosses the border of an area is cut there: a rule counts for all of it */
        int e = n->path[j].node % N;
        write_track(f, n, s->node, cls, cx(c), cy(c), cx(e), cy(e));
        i = j - 1;
    }
}

/* Each processor takes the next net. Those whose ways cross others, or that are open, look for new ones. Returns how many did.
 * With `pressure` 0 nothing may cross, so a way that another net was faster to take is looked for again. */
static int route_all(float pressure, int backwards) {
    int busy = 0;
    #pragma omp parallel for schedule(dynamic) num_threads(workers) reduction(+: busy)
    for (int k = 0; k < net_count; k++) {
        net *n = &nets[backwards ? net_count - 1 - k : k];
        int again = !n->steps || n->left > 0, tries = 0;
        do {
            if (late(until) && pressure) break;
            #pragma omp critical(ways)
            { stamp(n, -1); again |= drop_crossing(NULL, n, pressure > 0) > 0; if (!again) stamp(n, 1); }
            if (!again) break;
            busy += !tries;
            route(&seekers[omp_get_thread_num()], n, pressure);
            #pragma omp critical(ways)
            { again = !pressure && drop_crossing(NULL, n, 0) > 0; stamp(n, 1); }
        } while (again && ++tries < 20);
    }
    return busy;
}

static int open_count(void) { int sum = 0; for (int i = 0; i < net_count; i++) sum += nets[i].left > 0 ? nets[i].left : 0; return sum; }

static int open_nets(void) { int sum = 0; for (int i = 0; i < net_count; i++) sum += nets[i].left > 0; return sum; }

static net copy_of(const net *n) {
    net c = *n;
    c.room = n->steps + 1;
    c.path = need(c.room, sizeof *c.path);
    if (n->steps) memcpy(c.path, n->path, n->steps * sizeof *c.path);
    return c;
}
/* An open net takes the way that disturbs least. Those that it crosses look for another one. It tries that on a map of its own,
 * and the others see it only if no more is open then, and if nobody changed the same nets meanwhile. */
static void push_aside(seeker *w, net *n, float pressure) {
    int hit = 0, before, after, ok = 1;
    int *who = need(net_count, sizeof *who);
    net *was = need(net_count, sizeof *was), *is = need(net_count, sizeof *is);
    #pragma omp critical(ways)
    was[0] = copy_of(n);
    who[hit++] = (int)(n - nets);
    is[0] = copy_of(&was[0]);
    before = is[0].left;
    stamp_on(w->change, &was[0], -1);
    route(w, &is[0], pressure);
    after = is[0].left;
    stamp_on(w->change, &is[0], 1);
    shade(w->shade, &is[0], 1);
    #pragma omp critical(ways)
    for (int i = 0; i < net_count; i++) if (&nets[i] != n && nets[i].steps && in_shade(w->shade, &nets[i])) { who[hit] = i; was[hit++] = copy_of(&nets[i]); }
    shade(w->shade, &is[0], 0);
    for (int k = 1; k < hit; k++) {
        before += was[k].left;
        is[k] = copy_of(&was[k]);
        stamp_on(w->change, &was[k], -1);
        is[k].left += drop_crossing(w, &is[k], 0);
        stamp_on(w->change, &is[k], 1);
    }
    for (int k = 1; k < hit && ok; k++) {
        stamp_on(w->change, &is[k], -1);
        route(w, &is[k], 0);
        stamp_on(w->change, &is[k], 1);
        after += is[k].left;
        ok = after <= before;
    }
    ok = ok && after <= before && !late(until);
    for (int k = 0; k < hit; k++) { stamp_on(w->change, &is[k], -1); stamp_on(w->change, &was[k], 1); }      /* its own map is empty again */
    #pragma omp critical(ways)
    {
        for (int k = 0; k < hit && ok; k++) ok = nets[who[k]].version == was[k].version;
        if (ok) {
            for (int k = 0; k < hit; k++) stamp(&was[k], -1);
            for (int k = 0; k < hit; k++) {
                int steps = is[k].steps;
                if (drop_crossing(NULL, &is[k], 0)) { is[k].steps = steps; ok = 0; }
            }
            for (int k = 0; k < hit; k++) stamp(ok ? &is[k] : &was[k], 1);
            if (ok) for (int k = 0; k < hit; k++) { net *m = &nets[who[k]]; free(m->path); is[k].version++; *m = is[k]; is[k].path = NULL; }
        }
    }
    for (int k = 0; k < hit; k++) { free(was[k].path); free(is[k].path); }
    free(who); free(was); free(is);
}

/* All nets from the start: first they may cross and pay for it, then what still crosses is taken out and pushed aside. */
static void attempt(size_t all) {
    float pressure = 0.5f, start = now();
    for (int i = 0; i < workers; i++) seekers[i].near = 0;
    for (size_t i = 0; i < all; i++) map[i].history = 0;
    until = seconds;
    route_all(pressure, 0);
    int busy = 1, best = net_count, since = 0;
    until = start + (seconds - start) * 0.35f;
    for (int round = 0; round < 500 && busy && since < PATIENCE && !late(until); round++) {
        pressure = fminf(pressure * GROWTH, 1e9f);
        busy = route_all(pressure, round & 1);
        if (busy < best * 0.97f) { best = busy; since = 0; } else since++;
        printf("at %d %d\n", net_count - busy, net_count); if (fflush(stdout)) exit(3);      /* the app is gone */
    }
    until = now() + fmaxf(2, seconds * 0.1f);
    for (int i = 0; i < net_count; i++) { net *n = &nets[i]; stamp(n, -1); int hit = drop_crossing(NULL, n, 0); if (hit) n->left = hit; stamp(n, 1); }
    for (int i = 0; i < workers; i++) seekers[i].near = 1;
    route_all(0, 0);
    until = stopped ? 0 : fmaxf(now() + 2, seconds * 0.95f);
    int fewest = open_count();
    since = 0;
    for (int turn = 0; open_count() && since < LAST_PATIENCE && !late(until); turn++) {
        #pragma omp parallel for schedule(dynamic) num_threads(trying)
        for (int i = 0; i < net_count; i++) if (nets[i].left > 0 && !late(until)) push_aside(&seekers[omp_get_thread_num()], &nets[i], 2.0f + turn % 5 * 4);
        if (open_count() < fewest) { fewest = open_count(); since = 0; } else since++;
        printf("at %d %d\n", net_count - open_nets(), net_count); if (fflush(stdout)) exit(3);      /* the app is gone */
    }
}

int main(int argc, char **argv) {
    FILE *f = argc > 2 ? fopen(argv[1], "r") : NULL;
    if (!f || !read_input(f)) { fprintf(stderr, "autoroute in.txt out.txt: cannot read the board\n"); return 1; }
    fclose(f);

    begin = omp_get_wtime();
    snprintf(stop_file, sizeof stop_file, "%s.stop", argv[1]);
    W = (int)((right_x - left_x) / grid) + 2; H = (int)((bottom_y - top_y) / grid) + 2; N = W * H;
    size_t all = L * (size_t)N;
    map = need(all * families, sizeof *map); no_via = need(N, 1);
    used = need(all * classes, sizeof *used);
    trying = (int)fmaxf(1, fminf(TRYING, omp_get_num_procs() - 2));
    workers = (int)fmaxf(1, fminf(omp_get_num_procs() - 2, (MEMORY - all * (float)(classes + sizeof(uint64_t)) * trying) / (all * (sizeof(mark) + 1))));      /* the rest of the computer stays usable */
    seekers = need(workers, sizeof *seekers);
    for (int i = 0; i < workers; i++) { seekers[i].marks = need(all, sizeof(mark)); seekers[i].goal = need(all, 1);  seekers[i].joined = need(plane_count, 1); seekers[i].haste = HASTE; }
    draw_areas();
    draw_fixed();
    find_terminals();
    draw_planes();
    if (net_count) qsort(nets, net_count, sizeof *nets, shorter);

    if (trying > workers) trying = workers;
    for (int i = 0; i < trying; i++) { seekers[i].change = need(all * classes, 1); seekers[i].shade = need(all, sizeof(uint64_t)); }
    attempt(all);
    /* Without a way for the last ones, another order of the nets often has one. */
    for (int again = 1; again < ATTEMPTS && open_count() && !late(seconds * 0.6f); again++) {
        net *best = need(net_count, sizeof *best);
        int least = open_count();
        for (int i = 0; i < net_count; i++) { best[i] = nets[i]; stamp(&nets[i], -1); nets[i].path = NULL; nets[i].steps = nets[i].room = nets[i].left = 0; }
        for (int i = net_count - 1; i > 0; i--) {
            int j = rand() % (i + 1);
            net t = nets[i]; nets[i] = nets[j]; nets[j] = t;
            t = best[i]; best[i] = best[j]; best[j] = t;
        }
        attempt(all);
        int better = open_count() < least;
        for (int i = 0; i < net_count; i++) {
            if (!better) { stamp(&nets[i], -1); free(nets[i].path); nets[i] = best[i]; stamp(&nets[i], 1); }
            else free(best[i].path);
        }
        free(best);
    }
    for (int i = 0; i < trying; i++) { free(seekers[i].change); seekers[i].change = NULL; }
    for (int i = 0; i < workers; i++) seekers[i].near = 0;
    /* Now that nothing crosses, each may find a shorter way. */
    until = stopped ? 0 : now() + seconds * 0.1f;
    seekers[0].haste = 1.1f; 
    for (int turn = 0; turn < 2; turn++)
        for (int i = 0; i < net_count && !late(until); i++) {
            net *n = &nets[i], old = *n;
            stamp(n, -1);
            n->path = NULL; n->steps = n->room = 0;
            route(&seekers[0], n, 0);
            if (n->left > old.left) { free(n->path); *n = old; } else free(old.path);
            stamp(n, 1);
        }

    if (!(f = fopen(argv[2], "w"))) return 1;
    int left = 0;
    for (int i = 0; i < net_count; i++) { left += nets[i].left > 0 ? nets[i].left : 0; write_net(f, &nets[i]); }
    fprintf(f, "left %d\n", left);
    return fclose(f) ? 1 : 0;
}
