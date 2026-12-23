/*
 * scope.c - an oscilloscope: samples voltages at even times, and keeps those around a trigger.
 *
 * The workbench runs one emulator in each process, so there is one oscilloscope. It outlives a change of the circuit.
 */
#include "rp2040emu_api.h"
#include "devices.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

/* === CONTROL KNOBS === */
#define CHANNELS 4
#define SAMPLES  4096
#define BEFORE   0.25                         /* of the samples are from before the trigger */

static struct {
    emu_t  *on;                               /* NULL: off */
    double interval, next, level, late;       /* us, volts; `late`: when it goes on without a trigger */
    int    count, trigger, edge, channels;
    int    seen, hit;                         /* samples so far; the one at the trigger, -1 = none yet */
    bool   forced;                            /* there was no trigger */
    bool   net[CHANNELS];                     /* a net of the circuit, else a GPIO */
    int    id[CHANNELS], node[CHANNELS];
    float  ring[SAMPLES][CHANNELS];
} s;

static bool full(void) { return s.hit >= 0 && s.seen >= s.hit + s.count - (int)(s.count * BEFORE); }

/* The nodes have other numbers after every change of the circuit. */
void scope_rewire(emu_t *e)
{
    if (s.on != e) return;
    for (int i = 0; i < s.channels; i++) {
        char name[24];
        snprintf(name, sizeof name, "n%d", s.id[i]);
        s.node[i] = s.net[i] && e->vcd && e->vcd->sim ? icsim_net(e->vcd->sim, name) : -1;
    }
}

void scope_forget(emu_t *e) { if (s.on == e) s.on = NULL; }

int emu_scope(emu_t *e, double interval_us, int count, int trigger, double level, int edge, double wait_us, const char *channels)
{
    int used;
    char kind;
    s.on = NULL;
    s.channels = s.seen = 0;
    while (s.channels < CHANNELS && sscanf(channels, " %c%d%n", &kind, &s.id[s.channels], &used) == 2) {
        s.net[s.channels] = kind == 'n';
        if (kind != 'n' && (kind != 'g' || s.id[s.channels] < 0 || s.id[s.channels] >= PINS)) return 0;
        s.channels++;
        channels += used;
    }
    if (!s.channels || !(interval_us > 0) || count < 8 || count > SAMPLES || trigger >= s.channels) return 0;
    s.interval = interval_us; s.count = count; s.trigger = trigger; s.level = level; s.edge = edge;
    s.hit = -1;
    s.forced = false;
    s.next = emu_time_us(e);
    s.late = s.next + wait_us;
    s.on = e;
    e->gpio.drawn = ~(pins_t)0;
    scope_rewire(e);
    return s.channels;
}

double scope_next(emu_t *e) { return s.on == e && !full() ? s.next : INFINITY; }

void scope_tick(emu_t *e)
{
    double now = emu_time_us(e);
    if (now < scope_next(e)) return;
    float *at = s.ring[s.seen % s.count], *was = s.ring[(s.seen + s.count - 1) % s.count];
    for (int i = 0; i < s.channels; i++)
        at[i] = !s.net[i] ? (e->gpio.level >> s.id[i] & 1 ? (float)high_volts(e) : 0) : s.node[i] < 0 ? NAN : (float)icsim_volts(e->vcd->sim, s.node[i]);
    if (s.hit < 0 && s.seen >= (int)(s.count * BEFORE)) {
        double a = s.trigger < 0 ? 0 : was[s.trigger], b = s.trigger < 0 ? 0 : at[s.trigger];
        bool rose = a < s.level && b >= s.level, fell = a > s.level && b <= s.level;
        s.forced = s.trigger < 0 || now >= s.late;
        if ((s.edge >= 0 && rose) || (s.edge <= 0 && fell)) { s.hit = s.seen; s.forced = s.trigger < 0; }
        else if (s.forced) s.hit = s.seen;
    }
    s.seen++;
    s.next += s.interval;
    if (s.next < now) s.next = now + s.interval;           /* the program was reset, or the interval is too small */
}

int emu_scope_read(emu_t *e, float *out, int max, int *channels, int *hit)
{
    if (s.on != e || !full() || max < s.count * s.channels) return 0;
    for (int i = 0; i < s.count; i++) for (int k = 0; k < s.channels; k++) out[i * s.channels + k] = s.ring[(s.seen + i) % s.count][k];
    *channels = s.channels;
    *hit = s.forced ? -1 : s.hit - (s.seen - s.count);
    s.on = NULL;
    return s.count;
}
