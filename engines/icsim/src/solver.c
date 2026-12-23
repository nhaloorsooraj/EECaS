/*
 * solver.c - the voltages of one block of nets: nodal analysis, Newton's method, and steps in time.
 *
 * A step is calculated ahead, from t0 to t1. In between the voltages are on a straight line, so the moment a threshold
 * is crossed is known before it comes. When something changes earlier, the block goes back to that moment.
 */
#include "engine.h"
#include <math.h>
#include <string.h>

/* === CONTROL KNOBS === */
#define LEAK        1e-12                     /* siemens from every net to ground, so that none floats in the matrix */
#define SETTLE_DT   1e-10                     /* s, the step that stands for "at once" */
#define FIRST_DT    1e-6
#define MIN_DT      1e-11
#define MAX_DT      0.02
#define ROUNDS      80                        /* of Newton's method */
#define EXACT       1e-6                      /* V, when it is done */
#define MAX_JUMP    5.0                       /* V, per round of nonlinear blocks */

double node_volts(icsim_t *s, int node)
{
    if (node < 0) return 0;
    node_t *n = &s->node[node];
    if (n->fixed || n->block < 0) return n->v0;
    block_t *b = &s->block[n->block];
    if (b->t1 == IC_NEVER || s->now <= b->t0) return n->v0;
    if (s->now >= b->t1) return n->v1;
    return n->v0 + (n->v1 - n->v0) * ((double)(s->now - b->t0) / (double)(b->t1 - b->t0));
}

/* ---------------- what parts add to the matrix ---------------------------- */
static int node_of(ic_t *ic, int pin) { return pin < 0 ? -1 : ic->pin[pin].node; }
static double tried(ic_solve_t *s, int node)
{
    if (node < 0) return 0;
    node_t *n = &s->sim->node[node];
    return !n->fixed && &s->sim->block[n->block] == s->block ? s->v[n->row] : node_volts(s->sim, node);
}
static void add(ic_solve_t *s, int row, int column, double g)
{
    if (row < 0 || s->sim->node[row].fixed || g == 0) return;
    node_t *r = &s->sim->node[row];
    if (column >= 0 && !s->sim->node[column].fixed && s->sim->node[column].block == r->block) s->g[r->row * s->block->n + s->sim->node[column].row] += g;
    else s->i[r->row] -= g * tried(s, column);
}
static void inject(ic_solve_t *s, int row, double amps) { if (row >= 0 && !s->sim->node[row].fixed) s->i[s->sim->node[row].row] += amps; }

double ics_volts(ic_t *ic, ic_solve_t *s, int pin) { return tried(s, node_of(ic, pin)); }
double ics_dt(ic_solve_t *s) { return s->dt; }
double ics_time(ic_t *ic, ic_solve_t *s) { return (double)ic->sim->now * 1e-12 + (s->settling ? 0 : s->dt); }
bool ics_settling(ic_solve_t *s) { return s->settling; }
void ics_limited(ic_solve_t *s) { s->limited = true; }
void ics_transfer(ic_t *ic, ic_solve_t *s, int from, int to, int plus, int minus, double g)
{
    int f = node_of(ic, from), t = node_of(ic, to), p = node_of(ic, plus), m = node_of(ic, minus);
    add(s, f, p, g); add(s, f, m, -g); add(s, t, p, -g); add(s, t, m, g);
}
void ics_conductance(ic_t *ic, ic_solve_t *s, int a, int b, double g) { ics_transfer(ic, s, a, b, a, b, g); }
void ics_current(ic_t *ic, ic_solve_t *s, int from, int to, double amps) { inject(s, node_of(ic, from), -amps); inject(s, node_of(ic, to), amps); }

/* ---------------- one solution --------------------------------------------- */
static bool gauss(double *g, double *x, int n)
{
    for (int c = 0; c < n; c++) {
        int best = c;
        for (int r = c + 1; r < n; r++) if (fabs(g[r * n + c]) > fabs(g[best * n + c])) best = r;
        if (fabs(g[best * n + c]) < 1e-30) return false;
        if (best != c) {
            for (int k = c; k < n; k++) { double t = g[c * n + k]; g[c * n + k] = g[best * n + k]; g[best * n + k] = t; }
            double t = x[c]; x[c] = x[best]; x[best] = t;
        }
        for (int r = c + 1; r < n; r++) {
            double f = g[r * n + c] / g[c * n + c];
            if (f == 0) continue;
            for (int k = c + 1; k < n; k++) g[r * n + k] -= f * g[c * n + k];
            x[r] -= f * x[c];
        }
    }
    for (int r = n - 1; r >= 0; r--) {
        for (int k = r + 1; k < n; k++) x[r] -= g[r * n + k] * x[k];
        x[r] /= g[r * n + r];
    }
    return true;
}

/* Starts with the voltages in s->v and leaves the new ones there. */
static bool newton(ic_solve_t *s)
{
    block_t *b = s->block;
    icsim_t *sim = s->sim;
    for (int round = 0; round < ROUNDS; round++) {
        memset(s->g, 0, sizeof(double) * (size_t)(b->n * b->n));
        memset(s->i, 0, sizeof(double) * (size_t)b->n);
        s->limited = false;
        for (int k = 0; k < b->n; k++) {
            node_t *n = &sim->node[b->node[k]];
            double sum = LEAK;
            for (int d = 0; d < n->ndrives; d++) {
                drive_t *w = &sim->ic[n->drives[d].ic]->pin[n->drives[d].index].now;
                if (w->g == 0) continue;
                sum += w->g;
                if (w->ref >= 0 && !sim->node[w->ref].fixed && sim->node[w->ref].block == n->block) s->g[k * b->n + sim->node[w->ref].row] -= w->g;
                else s->i[k] += w->g * tried(s, w->ref);
                s->i[k] += w->g * w->offset;
            }
            s->g[k * b->n + k] += sum;
        }
        for (int k = 0; k < b->nic; k++) { ic_t *ic = sim->ic[b->ic[k]]; ic->model->load(ic, s); }
        if (!gauss(s->g, s->i, b->n)) return false;
        double change = 0;
        for (int k = 0; k < b->n; k++) {
            double d = s->i[k] - s->v[k];
            if (isnan(d)) return false;
            if (b->nonlinear && fabs(d) > MAX_JUMP) { d = d > 0 ? MAX_JUMP : -MAX_JUMP; s->limited = true; }
            s->v[k] += d;
            change = fmax(change, fabs(d) / (1 + 1e-3 * fabs(s->v[k])));
        }
        if (!b->nonlinear || (change < EXACT && !s->limited)) return true;
    }
    return false;
}

/* Brings the memories and voltages of the block to sim->now. */
void arrive(icsim_t *sim, block_t *b)
{
    if (b->t1 == IC_NEVER) { b->t0 = sim->now; return; }
    double share = sim->now >= b->t1 ? 1 : (double)(sim->now - b->t0) / (double)(b->t1 - b->t0);
    for (int k = 0; k < b->nic; k++) { ic_t *ic = sim->ic[b->ic[k]]; if (ic->model->on_step) ic->model->on_step(ic, share, (double)(b->t1 - b->t0) * 1e-12); }
    for (int k = 0; k < b->n; k++) { node_t *n = &sim->node[b->node[k]]; n->v0 = n->v1 = node_volts(sim, b->node[k]); }
    b->t0 = sim->now;
    b->t1 = IC_NEVER;
}

static void trouble(icsim_t *sim, block_t *b) { for (int k = 0; k < b->nic; k++) ic_note(sim->ic[b->ic[k]], "the voltages here cannot be calculated"); }

void solve_block(icsim_t *sim, block_t *b)
{
    ic_solve_t s = { sim, b, sim->work, sim->work + b->n * b->n, sim->work + b->n * b->n + b->n, SETTLE_DT, true, false };
    arrive(sim, b);
    if (b->dirty) {                           /* something jumped */
        b->dirty = false;
        for (int k = 0; k < b->n; k++) s.v[k] = sim->node[b->node[k]].v0;
        if (!newton(&s)) trouble(sim, b);
        for (int k = 0; k < b->nic; k++) {
            ic_t *ic = sim->ic[b->ic[k]];
            if (ic->model->error) { ic->model->error(ic, &s); ic->model->on_step(ic, 1, 0); }
        }
        for (int k = 0; k < b->n; k++) sim->node[b->node[k]].v0 = sim->node[b->node[k]].v1 = s.v[k];
        b->dt = fmin(b->dt, fmax(b->last, FIRST_DT));      /* what was exact enough before may be so again */
    }
    if (!b->memory) return;
    s.settling = false;
    double dt = b->dt;
    for (;;) {
        s.dt = dt;
        for (int k = 0; k < b->n; k++) s.v[k] = sim->node[b->node[k]].v0;
        double error = 0;
        bool ok = newton(&s);
        for (int k = 0; ok && k < b->nic; k++) { ic_t *ic = sim->ic[b->ic[k]]; if (ic->model->error) error = fmax(error, ic->model->error(ic, &s)); }
        if ((ok && error <= 1) || dt <= MIN_DT) {
            if (!ok) trouble(sim, b);
            b->dt = fmin(MAX_DT, dt * fmin(3, 0.9 / sqrt(fmax(error, 1e-4))));
            break;
        }
        dt = fmax(MIN_DT, ok ? dt * fmax(0.1, 0.9 / sqrt(error)) : dt / 8);
    }
    for (int k = 0; k < b->n; k++) sim->node[b->node[k]].v1 = s.v[k];
    b->last = dt;
    b->t1 = b->t0 + (ic_time)(dt * 1e12);
    if (b->t1 == b->t0) b->t1++;
}
