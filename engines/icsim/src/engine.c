/* engine.c - the circuit, its events in the order of time, and what models may call. */
#include "engine.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* === CONTROL KNOBS === */
#define OUTPUT_OHMS   40.0                    /* of a logic output */
#define POWER_ON      1.5                     /* V at the supply from which a chip works */
#define SAME_TIME     20000                   /* events without time going on, before the circuit is called unstable */
#define TOO_FAST      20000                   /* changes of one chip's outputs in a millisecond: no computer keeps up */
#define STRONG        0.01                    /* siemens from which an output can take part in a short circuit */
#define PULL_LIMIT    1e-9                    /* siemens below which a net counts as open */

#define POWER_WATCH(IC) ((IC)->pins)
static ic_time least(ic_time a, ic_time b) { return a < b ? a : b; }

void *grow(void *list, int count, int *room, size_t size)
{
    if (count < *room) return list;
    int bigger = *room ? *room * 2 : 32;
    list = realloc(list, size * (size_t)bigger);
    if (!list) abort();
    memset((char *)list + size * (size_t)*room, 0, size * (size_t)(bigger - *room));
    *room = bigger;
    return list;
}

/* ---------------- events --------------------------------------------------- */
static void refresh_due(ic_t *ic)
{
    ic_time t = IC_NEVER;
    for (int i = 0; i < ic->pins; i++) t = least(t, ic->pin[i].due);
    for (int i = 0; i < ic->pins + 1 + WATCHES; i++) if (ic->watch[i].node >= 0) t = least(t, ic->watch[i].due);
    for (int i = 0; i < TIMERS; i++) t = least(t, ic->timer[i]);
    ic->due = t;
}

static ic_time block_end(icsim_t *s, int node)
{
    return node < 0 || s->node[node].fixed ? IC_NEVER : s->block[s->node[node].block].t1;
}
static double end_volts(icsim_t *s, int node, ic_time end)
{
    if (node < 0 || s->node[node].fixed) return node_volts(s, node);
    block_t *b = &s->block[s->node[node].block];
    if (b->t1 == IC_NEVER) return s->node[node].v0;
    return s->node[node].v0 + (s->node[node].v1 - s->node[node].v0) * ((double)(end - b->t0) / (double)(b->t1 - b->t0));
}

/* When the watched voltage crosses its threshold, as far as it is known now. */
static void aim(ic_t *ic, watch_t *w)
{
    icsim_t *s = ic->sim;
    double side = w->above ? -1 : 1;          /* waiting to go up or down */
    double f = side * (node_volts(s, w->node) - w->factor * node_volts(s, w->other) - w->offset) - w->band / 2;
    w->due = IC_NEVER;
    if (f > 0) w->due = s->now;
    else {
        ic_time end = least(block_end(s, w->node), block_end(s, w->other));
        if (end != IC_NEVER && end > s->now) {
            double g = side * (end_volts(s, w->node, end) - w->factor * end_volts(s, w->other, end) - w->offset) - w->band / 2;
            if (g > 0) w->due = s->now + 1 + (ic_time)((double)(end - s->now) * (f / (f - g)));
        }
    }
}

static void mark(icsim_t *s, int node)
{
    if (node >= 0 && !s->node[node].fixed && s->ready) s->block[s->node[node].block].dirty = true;
}

static void after_solving(icsim_t *s, block_t *b)
{
    for (int k = 0; k < b->n; k++) {
        node_t *n = &s->node[b->node[k]];
        for (int i = 0; i < n->nwatches; i++) { ic_t *ic = s->ic[n->watches[i].ic]; aim(ic, &ic->watch[n->watches[i].index]); refresh_due(ic); }
        for (int i = 0; i < n->nfollowers; i++) {           /* outputs that swing to this net, as a supply behind a switch */
            ic_pin_t *p = &s->ic[n->followers[i].ic]->pin[n->followers[i].index];
            if (p->now.g == 0 || p->now.ref != b->node[k] || s->node[p->node].fixed || s->node[p->node].block == n->block) continue;
            double want = n->v1 + p->now.offset, has = s->node[p->node].v0;
            if (fabs(want - has) > 0.02 && s->node[p->node].ndrives) mark(s, p->node);
        }
    }
}

static void set_power(ic_t *ic, bool on)
{
    ic->powered = on;
    for (int i = 0; i < TIMERS; i++) ic->timer[i] = IC_NEVER;
    for (int i = 0; i < ic->pins; i++) {
        ic->pin[i].due = IC_NEVER;
        if (!on && ic->pin[i].now.g != 0) { ic->pin[i].now.g = 0; mark(ic->sim, ic->pin[i].node); }
    }
    if (on && ic->model->start) ic->model->start(ic);
    refresh_due(ic);
}

static void crossed(ic_t *ic, int k)
{
    watch_t *w = &ic->watch[k];
    w->above = !w->above;
    aim(ic, w);
    if (k == POWER_WATCH(ic)) set_power(ic, w->above);
    else if (!ic->powered) return;
    else if (k < ic->pins) {
        if (ic->model->i2c && (k == ic->bus.sda || k == ic->bus.scl)) i2c_edge(ic, k, w->above);
        else if (ic->model->on_edge) ic->model->on_edge(ic, k, w->above);
    }
    else if (ic->model->on_threshold) ic->model->on_threshold(ic, k - ic->pins - 1, w->above);
}

static void happen(ic_t *ic)
{
    icsim_t *s = ic->sim;
    s->events++;
    for (int i = 0; i < ic->pins; i++) {
        ic_pin_t *p = &ic->pin[i];
        if (p->due > s->now) continue;
        p->due = IC_NEVER;
        if (p->now.g == p->next.g && p->now.offset == p->next.offset && p->now.ref == p->next.ref) continue;
        p->now = p->next;
        mark(s, p->node);
        if (s->now - ic->counted > IC_MS(1)) { ic->counted = s->now; ic->changes = 0; }
        if (++ic->changes > TOO_FAST) { ic_note(ic, "switched off: it oscillates too fast to simulate"); set_power(ic, false); return; }
    }
    for (int i = 0; i < ic->pins + 1 + WATCHES; i++) if (ic->watch[i].node >= 0 && ic->watch[i].due <= s->now) crossed(ic, i);
    for (int i = 0; i < TIMERS; i++) if (ic->timer[i] <= s->now) { ic->timer[i] = IC_NEVER; if (ic->powered && ic->model->on_timer) ic->model->on_timer(ic, i); }
    refresh_due(ic);
}

unsigned icsim_events(icsim_t *s) { return s->events; }
ic_time icsim_next(icsim_t *s)
{
    ic_time t = IC_NEVER;
    for (int i = 0; i < s->blocks; i++) t = least(t, s->block[i].dirty ? s->now : s->block[i].t1);
    for (int i = 0; i < s->ics; i++) t = least(t, s->ic[i]->due);
    return t;
}

void icsim_run(icsim_t *s, ic_time until)
{
    ic_time last = -1;
    int same = 0;
    for (;;) {
        ic_time t = icsim_next(s);
        if (t > until) break;
        if (t > s->now) s->now = t;
        if (s->now != last) { last = s->now; same = 0; }
        else if (++same > SAME_TIME) {
            for (int i = 0; i < s->ics; i++) if (s->ic[i]->due <= s->now) {
                ic_note(s->ic[i], "changes without end: a loop without a delay");
                set_power(s->ic[i], false);
                for (int k = 0; k < s->ic[i]->pins + 1 + WATCHES; k++) s->ic[i]->watch[k].due = IC_NEVER;
                refresh_due(s->ic[i]);
            }
            same = 0;
        }
        for (int i = 0; i < s->blocks; i++) if (s->block[i].dirty || s->block[i].t1 <= s->now) { solve_block(s, &s->block[i]); after_solving(s, &s->block[i]); }
        for (int i = 0; i < s->ics; i++) if (s->ic[i]->due <= s->now) happen(s->ic[i]);
        if (s->look) s->look(s->look_of, s->now);
    }
    if (until > s->now) s->now = until;
}

/* ---------------- what models call ----------------------------------------- */
void *ic_state(ic_t *ic) { return ic->state; }
const ic_model_t *ic_model(ic_t *ic) { return ic->model; }
ic_time ic_now(ic_t *ic) { return ic->sim->now; }
int ic_read(ic_t *ic, int pin) { return ic->watch[pin].above; }
double ic_volts(ic_t *ic, int pin) { return pin < 0 ? 0 : node_volts(ic->sim, ic->pin[pin].node); }
double ic_supply(ic_t *ic) { return ic_volts(ic, ic->supply) - ic_volts(ic, ic->ground); }

int ic_pin(ic_t *ic, const char *name)
{
    pin_info_t info[MAX_IC_PINS];
    int n = read_pins(ic->model, info);
    for (int i = 0; i < n; i++) if (!strcmp(info[i].name, name)) return i;
    return -1;
}
double ic_param(ic_t *ic, const char *name)
{
    for (int i = 0; i < ic->params; i++) if (!strcmp(ic->param[i].name, name)) return ic->param[i].value;
    return NAN;
}

const char *ic_text(ic_t *ic, const char *name)
{
    for (int i = 0; i < ic->params; i++) if (!strcmp(ic->param[i].name, name)) return ic->param[i].text;
    return "";
}

static void plan(ic_t *ic, int pin, drive_t d, ic_time delay)
{
    ic_pin_t *p = &ic->pin[pin];
    drive_t *last = p->due == IC_NEVER ? &p->now : &p->next;
    if (last->g == d.g && (d.g == 0 || (last->ref == d.ref && last->offset == d.offset))) return;      /* already so, or on its way */
    p->next = d;
    p->due = ic->sim->now + delay;            /* replaces a change still under way: pulses shorter than the delay are lost */
    ic->due = least(ic->due, p->due);
}
void ic_drive_from(ic_t *ic, int pin, int rail, double offset, double ohms, ic_time delay)
{
    plan(ic, pin, (drive_t){ rail < 0 ? -1 : ic->pin[rail].node, offset, 1 / ohms }, delay);
}
void ic_release(ic_t *ic, int pin, ic_time delay) { plan(ic, pin, (drive_t){ -1, 0, 0 }, delay); }
void ic_drive(ic_t *ic, int pin, int level, ic_time delay)
{
    if (level < 0) ic_release(ic, pin, delay);
    else ic_drive_from(ic, pin, level ? ic->supply : ic->ground, 0, OUTPUT_OHMS, delay);
}
void ic_timer(ic_t *ic, int id, ic_time after)
{
    ic->timer[id] = after < 0 ? IC_NEVER : ic->sim->now + after;
    ic->due = least(ic->due, ic->timer[id]);
}

static void watch(ic_t *ic, int k, int node, int other, double factor, double offset, double band)
{
    watch_t *w = &ic->watch[k];
    bool was = w->above;
    *w = (watch_t){ node, other, factor, offset, band, was, IC_NEVER };
}
/* Only in build(): the engine lists the watches of each net once. */
void ic_watch(ic_t *ic, int id, int pin, int other, double factor, double offset, double band)
{
    watch(ic, ic->pins + 1 + id, ic->pin[pin].node, other < 0 ? -1 : ic->pin[other].node, factor, offset, band);
}
void ic_note(ic_t *ic, const char *text) { snprintf(ic->note, sizeof ic->note, "%s", text); }

ic_t *ic_inside(ic_t *ic, const char *model, const char *params, const int *pins)
{
    int nodes[MAX_IC_PINS];
    char name[sizeof ic->name];
    pin_info_t info[MAX_IC_PINS];
    int n = read_pins(icsim_find(model), info);
    for (int i = 0; i < n; i++) nodes[i] = ic->pin[pins[i]].node;
    snprintf(name, sizeof name, "%.36s/%d", ic->name, ic->inner++);
    return icsim_add(ic->sim, model, name, params, nodes);
}

/* ---------------- building -------------------------------------------------- */
icsim_t *icsim_new(void) { return calloc(1, sizeof(icsim_t)); }

static void forget_lists(icsim_t *s)
{
    for (int i = 0; i < s->nodes; i++) { free(s->node[i].drives); free(s->node[i].watches); free(s->node[i].followers); }
    for (int i = 0; i < s->blocks; i++) { free(s->block[i].node); free(s->block[i].ic); }
    free(s->block); free(s->work);
}
void icsim_free(icsim_t *s)
{
    if (!s) return;
    forget_lists(s);
    for (int i = 0; i < s->ics; i++) { free(s->ic[i]->state); free(s->ic[i]); }
    free(s->ic); free(s->node); free(s->net); free(s);
}

int icsim_node(icsim_t *s)
{
    s->node = grow(s->node, s->nodes, &s->node_room, sizeof(node_t));
    s->node[s->nodes].block = -1;
    return s->nodes++;
}
void icsim_fix(icsim_t *s, int node, double volts)
{
    node_t *n = &s->node[node];
    if (n->fixed && n->v0 == volts) return;
    n->fixed = true; n->v0 = n->v1 = volts;
    if (!s->ready) return;
    /* A supply changes: every part that sees it has to look again. */
    for (int i = 0; i < s->blocks; i++) s->block[i].dirty = true;
    for (int i = 0; i < n->nwatches; i++) { ic_t *ic = s->ic[n->watches[i].ic]; aim(ic, &ic->watch[n->watches[i].index]); refresh_due(ic); }
}

ic_t *icsim_add(icsim_t *s, const char *model, const char *name, const char *params, const int *nodes)
{
    const ic_model_t *m = icsim_find(model);
    if (!m) return NULL;
    ic_t *ic = calloc(1, sizeof *ic);
    if (!ic) abort();
    pin_info_t info[MAX_IC_PINS];
    ic->sim = s; ic->model = m; ic->supply = ic->ground = -1; ic->due = IC_NEVER;
    snprintf(ic->name, sizeof ic->name, "%s", name);
    ic->pins = read_pins(m, info);
    ic->state = calloc(1, m->state_size + 1);
    ic->params = read_params(m, ic->param);
    for (int i = 0; i < TIMERS; i++) ic->timer[i] = IC_NEVER;
    for (int i = 0; i < ic->pins + 1 + WATCHES; i++) ic->watch[i] = (watch_t){ .node = -1, .other = -1, .due = IC_NEVER };
    for (int i = 0; i < ic->pins; i++) {
        ic->pin[i] = (ic_pin_t){ nodes[i], info[i].kind, { -1, 0, 0 }, { -1, 0, 0 }, IC_NEVER };
        if (info[i].kind == IC_SUPPLY && ic->supply < 0) ic->supply = i;
        if (info[i].kind == IC_GROUND && ic->ground < 0) ic->ground = i;
    }
    while (params && *params) {               /* "ohms=4k7 ..." */
        char word[176];
        int used = 0;
        if (sscanf(params, " %175s%n", word, &used) != 1) break;
        params += used;
        char *eq = strchr(word, '=');
        if (!eq) continue;
        *eq = 0;
        for (int i = 0; i < ic->params; i++) if (!strcmp(ic->param[i].name, word)) snprintf(ic->param[i].text, sizeof ic->param[i].text, "%s", eq + 1);
        icsim_set(ic, word, icsim_number(eq + 1));
    }
    double band = m->band > 0 ? m->band : 0.3;
    if (m->i2c) { ic->bus.sda = ic_pin(ic, m->i2c->sda); ic->bus.scl = ic_pin(ic, m->i2c->scl); }
    int supply = ic->supply < 0 ? -1 : nodes[ic->supply], ground = ic->ground < 0 ? -1 : nodes[ic->ground];
    for (int i = 0; i < ic->pins; i++) {
        if (info[i].kind != IC_IN && info[i].kind != IC_IO) continue;
        if (m->input == IC_TTL || supply < 0) watch(ic, i, nodes[i], ground, 1, 1.4, band);
        else watch(ic, i, nodes[i], supply, 0.5, 0, band);
    }
    if (supply >= 0) watch(ic, POWER_WATCH(ic), supply, ground, 1, POWER_ON, 0.2);
    s->ic = grow(s->ic, s->ics, &s->ic_room, sizeof(ic_t *));
    s->ic[s->ics++] = ic;
    if (m->build) m->build(ic);
    return ic;
}

static int root(int *parent, int i) { while (parent[i] != i) i = parent[i] = parent[parent[i]]; return i; }
static void list_add(link_t **list, int *count, int ic, int index)
{
    *list = realloc(*list, sizeof(link_t) * (size_t)(*count + 1));
    if (!*list) abort();
    (*list)[(*count)++] = (link_t){ ic, index };
}

static void make_blocks(icsim_t *s)
{
    int *parent = malloc(sizeof(int) * (size_t)(s->nodes + 1)), largest = 1;
    for (int i = 0; i < s->nodes; i++) parent[i] = i;
    for (int i = 0; i < s->ics; i++) {
        ic_t *ic = s->ic[i];
        int first = -1;
        for (int k = 0; ic->model->load && k < ic->pins; k++) {
            int n = ic->pin[k].node;
            if (s->node[n].fixed) continue;
            if (first < 0) first = n; else parent[root(parent, n)] = root(parent, first);
        }
    }
    s->block = calloc((size_t)s->nodes + 1, sizeof(block_t));
    for (int i = 0; i < s->nodes; i++) {
        if (s->node[i].fixed) continue;
        int r = root(parent, i);
        if (s->node[r].block < 0) { s->node[r].block = s->blocks; s->block[s->blocks++] = (block_t){ .dirty = true, .t0 = s->now, .t1 = IC_NEVER, .dt = 1e-6 }; }
        block_t *b = &s->block[s->node[i].block = s->node[r].block];
        s->node[i].row = b->n;
        b->node = realloc(b->node, sizeof(int) * (size_t)(b->n + 1));
        b->node[b->n++] = i;
        if (b->n > largest) largest = b->n;
    }
    for (int i = 0; i < s->ics; i++) {
        const ic_model_t *m = s->ic[i]->model;
        for (int k = 0; m->load && k < s->ic[i]->pins; k++) {
            node_t *n = &s->node[s->ic[i]->pin[k].node];
            if (n->fixed) continue;
            block_t *b = &s->block[n->block];
            b->ic = realloc(b->ic, sizeof(int) * (size_t)(b->nic + 1));
            b->ic[b->nic++] = i;
            b->memory |= m->error != NULL; b->nonlinear |= m->nonlinear;
            break;
        }
    }
    free(parent);
    s->work = calloc((size_t)(largest * largest + 2 * largest), sizeof(double));
    if (!s->work) abort();
}

void icsim_ready(icsim_t *s, icsim_t *before, ic_time now)
{
    const ic_model_t *port = icsim_find("PORT");
    s->now = now;
    make_blocks(s);
    for (int i = 0; before && i < before->blocks; i++) arrive(before, &before->block[i]);      /* memories are those of the start of a step */
    for (int i = 0; i < s->ics; i++) {
        ic_t *ic = s->ic[i], *old = NULL;
        for (int k = 0; before && k < before->ics && !old; k++) if (before->ic[k]->model == ic->model && !strcmp(before->ic[k]->name, ic->name)) old = before->ic[k];
        if (old && ic->model != port) {      /* ports belong to the host, it has set them */
            memcpy(ic->state, old->state, ic->model->state_size);
            memcpy(ic->timer, old->timer, sizeof ic->timer);
            memcpy(ic->note, old->note, sizeof ic->note);
            ic->powered = old->powered;
            ic->bus = old->bus;
            for (int k = 0; k < ic->pins; k++) {            /* a reference is a net, and nets have new numbers */
                ic_pin_t *p = &ic->pin[k], *q = &old->pin[k];
                drive_t *to[] = { &p->now, &p->next }, *from[] = { &q->now, &q->next };
                for (int d = 0; d < 2; d++) {
                    *to[d] = *from[d];
                    for (int r = 0; r < ic->pins && from[d]->ref >= 0; r++) if (old->pin[r].node == from[d]->ref) { to[d]->ref = ic->pin[r].node; break; }
                }
                p->due = q->due;
            }
            for (int k = 0; k < ic->pins + 1 + WATCHES; k++) ic->watch[k].above = old->watch[k].above;
        }
        for (int k = 0; k < ic->pins; k++) {
            list_add(&s->node[ic->pin[k].node].drives, &s->node[ic->pin[k].node].ndrives, i, k);
            for (int r = 0; r < ic->pins && ic->pin[k].kind != IC_IN; r++)      /* pins whose voltage the outputs may take */
                if (r != k && (ic->pin[r].kind == IC_SUPPLY || ic->pin[r].kind == IC_GROUND || ic->pin[r].kind == IC_PASSIVE))
                    list_add(&s->node[ic->pin[r].node].followers, &s->node[ic->pin[r].node].nfollowers, i, k);
        }
        for (int k = 0; k < ic->pins + 1 + WATCHES; k++) {
            watch_t *w = &ic->watch[k];
            if (w->node < 0) continue;
            list_add(&s->node[w->node].watches, &s->node[w->node].nwatches, i, k);
            if (w->other >= 0) list_add(&s->node[w->other].watches, &s->node[w->other].nwatches, i, k);
        }
    }
    s->ready = true;
    /* Voltages first, so that levels that exist at power on are no edges. */
    for (int i = 0; i < s->blocks; i++) solve_block(s, &s->block[i]);
    for (int i = 0; i < s->ics; i++) {
        ic_t *ic = s->ic[i];
        bool fresh = !ic->powered;
        if (ic->supply < 0) { ic->powered = true; if (fresh && ic->model->start) ic->model->start(ic); }
        for (int k = 0; k < ic->pins + 1 + WATCHES; k++) {
            watch_t *w = &ic->watch[k];
            if (w->node < 0) continue;
            if (fresh && k != POWER_WATCH(ic)) w->above = node_volts(s, w->node) - w->factor * node_volts(s, w->other) - w->offset > 0;
            aim(ic, w);
        }
        refresh_due(ic);
    }
}

void icsim_look(icsim_t *s, void (*look)(void *of, ic_time now), void *of) { s->look = look; s->look_of = of; }

/* ---------------- the host -------------------------------------------------- */
double icsim_volts(icsim_t *s, int node)
{
    node_t *n = &s->node[node];
    if (n->fixed) return n->v0;
    block_t *b = &s->block[n->block];
    double g = 0;
    for (int k = 0; k < b->n && g < PULL_LIMIT; k++) {
        node_t *m = &s->node[b->node[k]];
        for (int i = 0; i < m->ndrives; i++) g += s->ic[m->drives[i].ic]->pin[m->drives[i].index].now.g;
    }
    bool held = g >= PULL_LIMIT;
    for (int k = 0; k < b->nic && !held; k++) {              /* a part that also touches ground or a supply */
        ic_t *ic = s->ic[b->ic[k]];
        for (int i = 0; i < ic->pins; i++) held |= s->node[ic->pin[i].node].fixed;
    }
    return held ? node_volts(s, node) : NAN;
}

bool icsim_shorted(icsim_t *s, int node)
{
    node_t *n = &s->node[node];
    double low = INFINITY, high = -INFINITY;
    for (int i = 0; i < n->ndrives; i++) {
        drive_t *d = &s->ic[n->drives[i].ic]->pin[n->drives[i].index].now;
        if (d->g < STRONG) continue;
        double v = node_volts(s, d->ref) + d->offset;
        low = fmin(low, v); high = fmax(high, v);
    }
    if (n->fixed && high >= low) { low = fmin(low, n->v0); high = fmax(high, n->v0); }
    return high - low > 0.5;
}

void icsim_set(ic_t *ic, const char *param, double value)
{
    for (int i = 0; i < ic->params; i++) {
        if (strcmp(ic->param[i].name, param) || ic->param[i].value == value) continue;
        ic->param[i].value = value;
        for (int k = 0; k < ic->pins; k++) mark(ic->sim, ic->pin[k].node);
    }
}

void icsim_port(ic_t *ic, double volts, double ohms)
{
    drive_t d = { -1, isnan(volts) ? 0 : volts, isnan(volts) ? 0 : 1 / ohms };
    if (d.g == ic->pin[0].now.g && d.offset == ic->pin[0].now.offset) return;
    ic->pin[0].now = d;
    mark(ic->sim, ic->pin[0].node);
}
const char *icsim_note(ic_t *ic) { return ic->note; }
void icsim_hear(ic_t *ic, const char *bytes, int n) { if (ic->model->hear && ic->powered) { ic->model->hear(ic, bytes, n); refresh_due(ic); } }
int icsim_talk(ic_t *ic, char *out, int max) { return ic->model->talk ? ic->model->talk(ic, out, max) : -1; }
double icsim_value(ic_t *ic, const char *what) { return ic->model->value ? ic->model->value(ic, what) : NAN; }
