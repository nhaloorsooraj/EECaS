/*
 * logic.c - a logic analyser: notes the time of every change on up to 16 wires, from a trigger on.
 *
 * It looks after every event of the circuit, so no change is too short for it. The workbench runs one emulator in each
 * process, so there is one analyser.
 */
#include "rp2040emu_api.h"
#include "devices.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

/* === CONTROL KNOBS === */
#define LINES   16
#define CHANGES (1 << 18)                     /* that are kept; a recording with more ends early */
#define BEFORE  0.1                           /* of the recording is from before the trigger */

static struct {
    emu_t   *on;                              /* NULL: off */
    double   level, length, start, hit;       /* volts, us; hit < 0: no trigger yet */
    int      trigger, edge, lines;            /* trigger -1: at once */
    int      id[LINES], node[LINES];          /* node -1: a GPIO that is on no net of the circuit */
    bool     net[LINES];
    unsigned seen, hit_at;                    /* changes so far; the one with the trigger */
    unsigned now;                             /* one bit for each line */
    double   time[CHANGES];
    uint16_t bits[CHANGES];
} l;

static void look(void *of, ic_time at)
{
    emu_t *e = of;
    if (l.on != e) return;
    double t = (double)at / 1e6;
    if (l.hit >= 0 && (t > l.hit + l.length * (1 - BEFORE) || l.seen - l.hit_at >= CHANGES * 3 / 4)) return;
    unsigned was = l.now, now = 0;
    for (int i = 0; i < l.lines; i++) {
        double v = !l.net[i] ? (e->gpio.level >> l.id[i] & 1 ? 5 : 0) : l.node[i] < 0 ? NAN : icsim_volts(e->vcd->sim, l.node[i]);
        now |= (unsigned)(isnan(v) ? was >> i & 1 : v > l.level) << i;
    }
    if (now == was && l.seen) return;
    l.time[l.seen % CHANGES] = t;
    l.bits[l.seen % CHANGES] = (uint16_t)now;
    l.now = now;
    if (l.hit < 0) {
        unsigned bit = l.trigger < 0 ? 0 : 1u << l.trigger;
        bool hit = !bit || (l.seen && ((was ^ now) & bit) && (l.edge == 0 || (l.edge > 0) == !!(now & bit)));
        if (hit) { l.hit = t; l.hit_at = l.seen; }
    }
    l.seen++;
}

/* A pad changed. */
void logic_pads(emu_t *e) { if (l.on == e) look(e, (ic_time)(emu_time_us(e) * 1e6)); }

void logic_rewire(emu_t *e)
{
    if (l.on != e) return;
    icsim_t *sim = e->vcd ? e->vcd->sim : NULL;
    for (int i = 0; i < l.lines; i++) {
        char name[24];
        snprintf(name, sizeof name, "n%d", l.id[i]);
        l.node[i] = sim && l.net[i] ? icsim_net(sim, name) : -1;
    }
    if (sim) icsim_look(sim, look, e);
    logic_pads(e);
}

void logic_forget(emu_t *e) { if (l.on == e) l.on = NULL; }

int emu_logic(emu_t *e, double length_us, int trigger, int edge, double level, const char *lines)
{
    int used;
    char kind;
    l.on = NULL;
    l.lines = 0;
    while (l.lines < LINES && sscanf(lines, " %c%d%n", &kind, &l.id[l.lines], &used) == 2) {
        l.net[l.lines] = kind == 'n';
        if (kind != 'n' && (kind != 'g' || l.id[l.lines] < 0 || l.id[l.lines] >= PINS)) return 0;
        l.lines++;
        lines += used;
    }
    if (!l.lines || !(length_us > 0) || trigger >= l.lines) return 0;
    l.length = length_us; l.trigger = trigger; l.edge = edge; l.level = level;
    l.seen = l.now = 0;
    l.hit = -1;
    l.start = emu_time_us(e);
    l.on = e;
    e->gpio.drawn = ~(pins_t)0;
    logic_rewire(e);
    return l.lines;
}

/* 0: still waiting or recording. */
int emu_logic_read(emu_t *e, int stop, double *time, uint16_t *bits, int max, double *hit, double *end)
{
    if (l.on != e || !l.seen) return 0;
    double now = emu_time_us(e), last = l.hit + l.length * (1 - BEFORE);
    bool full = l.hit >= 0 && l.seen - l.hit_at >= CHANGES * 3 / 4;
    if (!stop && !full && (l.hit < 0 || now < last)) return 0;
    unsigned newest = l.seen - 1, first = l.seen > CHANGES ? l.seen - CHANGES : 0, from = newest;
    *end = full ? l.time[newest % CHANGES] : l.hit < 0 || now < last ? now : last;
    double begin = fmax(l.start, l.hit < 0 ? now - l.length : l.hit - l.length * BEFORE);
    while (from > first && l.time[from % CHANGES] > begin) from--;           /* the last change before it says what was there */
    int n = 0;
    for (unsigned i = from; i <= newest && n < max; i++, n++) { time[n] = n ? l.time[i % CHANGES] : fmax(begin, l.time[i % CHANGES]); bits[n] = l.bits[i % CHANGES]; }
    *hit = l.hit;
    l.on = NULL;
    return n;
}
