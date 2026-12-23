/*
 * autoplace.c - puts parts on a board, close to what they are connected to.
 *
 *   autoplace in.txt out.txt [seed [spread]]      another seed gives another result. spread: times the free space around the parts
 *
 * Simulated annealing: parts are moved, turned and swapped at random. What makes the connections shorter is kept, what makes them
 * longer is kept now and then, at first often and in the end never. Parts may overlap at first, which gets more expensive all the time.
 * It says "at done 100" now and then. What still overlaps at the end looks for the best free place on the whole board.
 *
 * Input, in mm, y down:
 *   board grid edge seconds
 *   outline n x y ...
 *   hole n x y ...                                               nothing may stand here
 *   block sides x0 y0 x1 y1                                      copper that is there; sides: 1 front, 2 back
 *   net id weight
 *   part id fixed sides at_edge room x0 y0 x1 y1 n  x y net ...  its box and pads around its origin. A fixed one has places on the board.
 *                                                                room: free space that it likes around it; net -1 belongs to nobody
 *   near part pad part pad weight                                these two pads want to be together
 *   end
 * Output:
 *   part id x y angle                                            angle: 0, 90, 180 or 270, counter-clockwise on the screen
 *   left id                                                      no room
 */
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

/* === CONTROL KNOBS === */
#define MOVES_EACH   30000.0                  /* tries for each part, if the time allows */
#define FIRST_HEAT   1.5                      /* times the usual change of a move */
#define LAST_HEAT    0.002
#define OVERLAP_FROM 0.3                      /* mm of connection that 1 mm of overlap costs, at first and in the end */
#define OVERLAP_TO   60.0
#define CROWDED      0.25                     /* the same for the free space around a part */
#define EDGE_PULL    1.0                      /* and for a connector away from the edge */

typedef struct { double x, y; } point;
typedef struct { point *p; int n; } polygon;
typedef struct { double x0, y0, x1, y1; } rect;
typedef struct { point at; int net; } pad;
typedef struct { int with, own, other; double weight; } bond;
typedef struct {
    int id, sides, pads, turn, *nets, net_count, bonds;
    bool fixed, at_edge, placed;
    double room, x, y;
    rect box;
    pad *pad;
    bond *bond;
} part;
typedef struct { int part, pad; } pin;
typedef struct { int id, pins; double weight; pin *pin; } net;
typedef struct { int sides; rect box; } block;

static double grid = 0.5, edge = 0.4, seconds = 15;
static polygon outline, *holes; static int hole_count;
static part *parts; static int part_count;
static net *nets; static int net_count;
static block *blocks; static int block_count;
static rect board;
static double overlap_price;

static void *more(void *list, int count, size_t size)
{
    if (count & (count - 1)) return list;                    /* room doubles at each power of two */
    void *p = realloc(list, (size_t)(count ? count * 2 : 1) * size);
    if (!p) { fprintf(stderr, "Out of memory\n"); exit(2); }
    return p;
}

static uint64_t seed = 0x9E3779B97F4A7C15u;                  /* always the same: the result can be repeated */
static double chance(void)
{
    seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17;
    return (double)(seed >> 11) / 9007199254740992.0;
}
static int pick(int n) { return (int)(chance() * n); }

/* ---- Geometry ---- */
static point turned(point p, int turn)
{
    switch (turn & 3) {
    case 1: return (point){ p.y, -p.x };
    case 2: return (point){ -p.x, -p.y };
    case 3: return (point){ -p.y, p.x };
    }
    return p;
}
static point pad_at(const part *p, int i) { point q = turned(p->pad[i].at, p->turn); return (point){ q.x + p->x, q.y + p->y }; }
static rect box_at(const part *p)
{
    point a = turned((point){ p->box.x0, p->box.y0 }, p->turn), b = turned((point){ p->box.x1, p->box.y1 }, p->turn);
    return (rect){ fmin(a.x, b.x) + p->x, fmin(a.y, b.y) + p->y, fmax(a.x, b.x) + p->x, fmax(a.y, b.y) + p->y };
}
static rect grown(rect r, double by) { return (rect){ r.x0 - by, r.y0 - by, r.x1 + by, r.y1 + by }; }
/* The way that one of them has to move, 0 if they are apart. */
static double overlap(rect a, rect b)
{
    double w = fmin(a.x1, b.x1) - fmax(a.x0, b.x0), h = fmin(a.y1, b.y1) - fmax(a.y0, b.y0);
    return w <= 1e-6 || h <= 1e-6 ? 0 : fmin(w, h);
}
static double to_edge(const polygon *g, point q)
{
    double best = INFINITY;
    for (int i = 0; i < g->n; i++) {
        point a = g->p[i], b = g->p[(i + 1) % g->n];
        double dx = b.x - a.x, dy = b.y - a.y, l = dx * dx + dy * dy, t = l > 0 ? ((q.x - a.x) * dx + (q.y - a.y) * dy) / l : 0;
        t = fmax(0, fmin(1, t));
        best = fmin(best, hypot(a.x + t * dx - q.x, a.y + t * dy - q.y));
    }
    return best;
}
static bool inside(const polygon *g, point q)
{
    bool in = false;
    for (int i = 0, j = g->n - 1; i < g->n; j = i++) {
        point a = g->p[i], b = g->p[j];
        if ((a.y > q.y) != (b.y > q.y) && q.x < (b.x - a.x) * (q.y - a.y) / (b.y - a.y) + a.x) in = !in;
    }
    return in;
}
/* Does a side of the polygon run through the box? */
static bool crosses(const polygon *g, rect r)
{
    for (int i = 0; i < g->n; i++) {
        point a = g->p[i], b = g->p[(i + 1) % g->n];
        double from = 0, to = 1, d[2] = { b.x - a.x, b.y - a.y }, low[2] = { r.x0 - a.x, r.y0 - a.y }, high[2] = { r.x1 - a.x, r.y1 - a.y };
        bool hits = true;
        for (int k = 0; k < 2 && hits; k++) {
            if (fabs(d[k]) < 1e-9) { hits = low[k] < -1e-6 && high[k] > 1e-6; continue; }
            double t0 = low[k] / d[k], t1 = high[k] / d[k];
            from = fmax(from, fmin(t0, t1)); to = fmin(to, fmax(t0, t1));
            hits = from < to - 1e-9;
        }
        if (hits) return true;
    }
    return false;
}

/* ---- What a place costs ---- */
/* mm that the part has to move until it stands on the board and on nothing. 0: it may stay. */
static double trouble(const part *p, double *crowd)
{
    rect r = box_at(p), roomy = grown(r, p->room), wide = grown(r, edge - 1e-6);
    double sum = 0;
    if (crowd) *crowd = 0;
    point corner[4] = { { wide.x0, wide.y0 }, { wide.x1, wide.y0 }, { wide.x1, wide.y1 }, { wide.x0, wide.y1 } };
    if (wide.x0 < board.x0 || wide.y0 < board.y0 || wide.x1 > board.x1 || wide.y1 > board.y1 || outline.n != 4 || crosses(&outline, wide)) {
        for (int i = 0; i < 4; i++) if (!inside(&outline, corner[i])) sum += to_edge(&outline, corner[i]) + 0.1;
        if (sum == 0 && crosses(&outline, wide)) sum = 1;
    }
    for (int i = 0; i < hole_count; i++) {
        point middle = { (r.x0 + r.x1) / 2, (r.y0 + r.y1) / 2 };
        if (crosses(&holes[i], wide) || inside(&holes[i], middle)) sum += 1 + (inside(&holes[i], middle) ? to_edge(&holes[i], middle) : 0);
        else if (holes[i].n && holes[i].p[0].x > r.x0 && holes[i].p[0].x < r.x1 && holes[i].p[0].y > r.y0 && holes[i].p[0].y < r.y1) sum += 1;
    }
    for (int i = 0; i < block_count; i++) if (blocks[i].sides & p->sides) sum += overlap(r, blocks[i].box);
    for (int i = 0; i < part_count; i++) {
        const part *q = &parts[i];
        if (q == p || !q->placed || !(q->sides & p->sides)) continue;
        rect o = box_at(q);
        double near = overlap(roomy, grown(o, q->room));
        if (near == 0) continue;
        sum += overlap(r, o);
        if (crowd) *crowd += near;
    }
    return sum;
}

static double length_of(const net *n)
{
    rect r = { INFINITY, INFINITY, -INFINITY, -INFINITY };
    for (int i = 0; i < n->pins; i++) {
        if (!parts[n->pin[i].part].placed) continue;
        point q = pad_at(&parts[n->pin[i].part], n->pin[i].pad);
        r.x0 = fmin(r.x0, q.x); r.y0 = fmin(r.y0, q.y); r.x1 = fmax(r.x1, q.x); r.y1 = fmax(r.y1, q.y);
    }
    return r.x0 > r.x1 ? 0 : (r.x1 - r.x0 + r.y1 - r.y0) * n->weight;
}

static double cost(const part *p)
{
    double crowd, sum = trouble(p, &crowd) * overlap_price + crowd * CROWDED;
    for (int i = 0; i < p->net_count; i++) sum += length_of(&nets[p->nets[i]]);
    for (int i = 0; i < p->bonds; i++) {
        const bond *b = &p->bond[i];
        if (!parts[b->with].placed) continue;
        point a = pad_at(p, b->own), c = pad_at(&parts[b->with], b->other);
        sum += (fabs(a.x - c.x) + fabs(a.y - c.y)) * b->weight;
    }
    if (p->at_edge) {
        rect r = box_at(p);
        double best = INFINITY;
        point side[4] = { { (r.x0 + r.x1) / 2, r.y0 }, { (r.x0 + r.x1) / 2, r.y1 }, { r.x0, (r.y0 + r.y1) / 2 }, { r.x1, (r.y0 + r.y1) / 2 } };
        for (int i = 0; i < 4; i++) best = fmin(best, to_edge(&outline, side[i]));
        sum += best * EDGE_PULL;
    }
    return sum;
}

static double on_grid(double v) { return round(v / grid) * grid; }

/* ---- The search ---- */
static double now(void) { return (double)clock() / CLOCKS_PER_SEC; }

static void anneal(int *free_, int count)
{
    double wide = fmax(board.x1 - board.x0, board.y1 - board.y0), usual = 0, begun = now(), tries = MOVES_EACH * count;
    overlap_price = OVERLAP_FROM;
    for (int i = 0; i < 200; i++) {                          /* how much does a move change? */
        part *p = &parts[free_[pick(count)]], was = *p;
        double before = cost(p);
        p->x = board.x0 + chance() * (board.x1 - board.x0); p->y = board.y0 + chance() * (board.y1 - board.y0);
        usual += fabs(cost(p) - before) / 200;
        *p = was;
    }
    double done = 0, heat = usual * FIRST_HEAT;
    int said = 0;
    for (double i = 0; done < 1; i++) {
        if (fmod(i, 256) == 0) {
            if (done * 100 >= said) { printf("at %d 100\n", said); if (fflush(stdout)) exit(3); said += 2;      /* cannot write: the app is gone */  }
            done = fmax(i / tries, (now() - begun) / seconds);
            heat = usual * FIRST_HEAT * pow(LAST_HEAT / FIRST_HEAT, done);
            overlap_price = OVERLAP_FROM * pow(OVERLAP_TO / OVERLAP_FROM, done);
        }
        double reach = fmax(grid, wide * pow(1 - done, 2) * 0.5), what = chance();
        part *p = &parts[free_[pick(count)]], *q = what < 0.12 && count > 1 ? &parts[free_[pick(count)]] : NULL;
        if (q == p) continue;
        part was = *p, other = { 0 };
        double before = cost(p), after;
        if (q) {
            other = *q;
            before += cost(q);
            p->x = other.x; p->y = other.y; q->x = was.x; q->y = was.y;
        } else {
            if (what > 0.75) p->turn = (p->turn + 1 + pick(3)) & 3;
            if (what < 0.85) {
                p->x = on_grid(p->x + (chance() * 2 - 1) * reach + (chance() - 0.5) * grid);
                p->y = on_grid(p->y + (chance() * 2 - 1) * reach + (chance() - 0.5) * grid);
                p->x = fmax(board.x0, fmin(board.x1, p->x)); p->y = fmax(board.y0, fmin(board.y1, p->y));
            }
        }
        after = cost(p) + (q ? cost(q) : 0);
        if (after > before && chance() >= exp((before - after) / heat)) { *p = was; if (q) *q = other; }
    }
}

static double area(const part *p) { return (p->box.x1 - p->box.x0) * (p->box.y1 - p->box.y0); }
static int larger_first(const void *a, const void *b)
{
    double d = area(&parts[*(const int *)b]) - area(&parts[*(const int *)a]);
    return d > 0 ? 1 : d < 0 ? -1 : *(const int *)a - *(const int *)b;
}

/* The best place without overlap. Nearer to where it is now wins if two are as good. */
static bool settle(part *p)
{
    part best = *p, was = *p;
    double least = INFINITY;
    p->placed = true;
    for (int turn = 0; turn < 4; turn++)
        for (double y = on_grid(board.y0); y <= board.y1; y += grid)
            for (double x = on_grid(board.x0); x <= board.x1; x += grid) {
                p->x = x; p->y = y; p->turn = turn;
                if (trouble(p, NULL) > 0) continue;
                double c = cost(p) + hypot(x - was.x, y - was.y) * 0.01;
                if (c < least) { least = c; best = *p; }
            }
    *p = best;
    p->placed = least < INFINITY;
    return p->placed;
}

/* ---- Reading ---- */
static double number(FILE *f)
{
    double v;
    if (fscanf(f, "%lf", &v) != 1 || !isfinite(v)) { fprintf(stderr, "The input is damaged\n"); exit(2); }
    return v;
}
static polygon read_polygon(FILE *f)
{
    polygon g = { NULL, 0 };
    int n = (int)number(f);
    for (int i = 0; i < n; i++) {
        g.p = more(g.p, g.n, sizeof *g.p);
        double x = number(f);
        g.p[g.n++] = (point){ x, number(f) };
    }
    return g;
}
static rect read_rect(FILE *f)
{
    rect r;
    r.x0 = number(f); r.y0 = number(f); r.x1 = number(f); r.y1 = number(f);
    return r;
}
static int find_net(int id)
{
    for (int i = 0; i < net_count; i++) if (nets[i].id == id) return i;
    return -1;
}
static int find_part(int id)
{
    for (int i = 0; i < part_count; i++) if (parts[i].id == id) return i;
    fprintf(stderr, "There is no part %d\n", id);
    exit(2);
}
static void add_bond(int from, bond b)
{
    part *p = &parts[from];
    if (b.own < 0 || b.own >= p->pads || b.other < 0 || b.other >= parts[b.with].pads) { fprintf(stderr, "There is no such pad\n"); exit(2); }
    p->bond = more(p->bond, p->bonds, sizeof *p->bond);
    p->bond[p->bonds++] = b;
}

static void read_part(FILE *f)
{
    parts = more(parts, part_count, sizeof *parts);
    part *p = &parts[part_count];
    memset(p, 0, sizeof *p);
    p->id = (int)number(f); p->fixed = number(f) != 0; p->sides = (int)number(f); p->at_edge = number(f) != 0; p->room = number(f);
    p->box = read_rect(f);
    p->placed = true;
    int n = (int)number(f);
    for (int i = 0; i < n; i++) {
        p->pad = more(p->pad, p->pads, sizeof *p->pad);
        pad *a = &p->pad[p->pads];
        a->at.x = number(f); a->at.y = number(f);
        a->net = find_net((int)number(f));
        if (a->net >= 0) {
            net *w = &nets[a->net];
            w->pin = more(w->pin, w->pins, sizeof *w->pin);
            w->pin[w->pins++] = (pin){ part_count, p->pads };
            bool known = false;
            for (int k = 0; k < p->net_count; k++) known |= p->nets[k] == a->net;
            if (!known) { p->nets = more(p->nets, p->net_count, sizeof *p->nets); p->nets[p->net_count++] = a->net; }
        }
        p->pads++;
    }
    part_count++;
}

int main(int argc, char **argv)
{
    char word[16];
    FILE *f = argc >= 3 ? fopen(argv[1], "r") : NULL;
    if (!f) { fprintf(stderr, "autoplace in.txt out.txt\n"); return 1; }
    while (fscanf(f, "%15s", word) == 1 && strcmp(word, "end")) {
        if (!strcmp(word, "board")) { grid = fmax(0.05, number(f)); edge = number(f); seconds = number(f); }
        else if (!strcmp(word, "outline")) outline = read_polygon(f);
        else if (!strcmp(word, "hole")) { holes = more(holes, hole_count, sizeof *holes); holes[hole_count++] = read_polygon(f); }
        else if (!strcmp(word, "block")) { blocks = more(blocks, block_count, sizeof *blocks); blocks[block_count].sides = (int)number(f); blocks[block_count++].box = read_rect(f); }
        else if (!strcmp(word, "net")) { nets = more(nets, net_count, sizeof *nets); int id = (int)number(f); nets[net_count++] = (net){ id, 0, number(f), NULL }; }
        else if (!strcmp(word, "part")) read_part(f);
        else if (!strcmp(word, "near")) {
            int a = find_part((int)number(f)), i = (int)number(f), b = find_part((int)number(f)), k = (int)number(f);
            double weight = number(f);
            add_bond(a, (bond){ b, i, k, weight });
            add_bond(b, (bond){ a, k, i, weight });
        } else { fprintf(stderr, "What is %s?\n", word); return 2; }
    }
    fclose(f);
    for (int i = argc > 3 ? atoi(argv[3]) : 0; i > 0; i--) seed = seed * 6364136223846793005u + 1442695040888963407u;
    if (argc > 4) for (int i = 0; i < part_count; i++) parts[i].room *= atof(argv[4]);
    if (outline.n < 3) { fprintf(stderr, "The board has no outline\n"); return 2; }
    board = (rect){ INFINITY, INFINITY, -INFINITY, -INFINITY };
    for (int i = 0; i < outline.n; i++) {
        board.x0 = fmin(board.x0, outline.p[i].x); board.x1 = fmax(board.x1, outline.p[i].x);
        board.y0 = fmin(board.y0, outline.p[i].y); board.y1 = fmax(board.y1, outline.p[i].y);
    }

    int *free_ = malloc(sizeof *free_ * (size_t)(part_count + 1)), count = 0;
    if (!free_) return 2;
    for (int i = 0; i < part_count; i++) if (!parts[i].fixed) {
        free_[count++] = i;
        parts[i].x = on_grid(board.x0 + chance() * (board.x1 - board.x0));
        parts[i].y = on_grid(board.y0 + chance() * (board.y1 - board.y0));
        parts[i].turn = pick(4);
    }
    if (count) anneal(free_, count);
    qsort(free_, (size_t)count, sizeof *free_, larger_first);
    overlap_price = OVERLAP_TO;
    /* The large ones keep their places, the small ones find others more easily. */
    bool *stays = calloc((size_t)count + 1, sizeof *stays);
    if (!stays) return 2;
    for (int i = 0; i < count; i++) parts[free_[i]].placed = false;
    for (int i = 0; i < count; i++) stays[i] = parts[free_[i]].placed = trouble(&parts[free_[i]], NULL) == 0;
    for (int i = 0; i < count; i++) if (!stays[i]) settle(&parts[free_[i]]);

    FILE *out = fopen(argv[2], "w");
    if (!out) { fprintf(stderr, "Cannot write %s\n", argv[2]); return 1; }
    for (int i = 0; i < count; i++) {
        part *p = &parts[free_[i]];
        if (p->placed) fprintf(out, "part %d %.4f %.4f %d\n", p->id, p->x, p->y, p->turn * 90);
        else fprintf(out, "left %d\n", p->id);
    }
    return fclose(out) ? 1 : 0;
}
