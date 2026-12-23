/*
 * link.c - boards whose pins are wired to each other. They run in step, so that serial lines, I2C, SPI and
 * programs that work a pin by themselves reach the other board as on real wires.
 *
 * The chip that is furthest behind runs next, and stops when it changes a pin that is joined. Another chip can be ahead by
 * at most `window`, and sees the change that much late. A chip that sleeps cannot change anything, so it holds nobody up.
 */
#include "rp2040emu_api.h"
#include "../avr/atmega.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

/* === CONTROL KNOBS === */
#define QUIET_US 0.25                 /* window while nothing is sent */
#define BUSY_US  0.06                 /* and during a transfer */
#define ROUNDING 1e-5                 /* us: so close to the end is there */
#define ACTIVE_US 200                 /* a transfer lasts this long after the last change */

void   emu_advance(emu_t *e, double until_us);              /* rp2040emu_api.c */
double emu_quiet_until(emu_t *e);
void   emu_devices_tick(emu_t *e, bool follow);              /* parts.c */
bool   emu_device_owns(emu_t *e, int pin);                  /* devices.c */

typedef struct { int n; struct { uint8_t chip, pin; } at[LINK_PINS]; } join_t;
struct emu_link {
    emu_t  *chip[LINK_CHIPS];
    double zero[LINK_CHIPS];          /* the chip's own time at time 0 of the link */
    int    chips, joins;
    join_t join[LINK_JOINS];
    double now, active;
};

emu_link_t *emu_link(emu_t **chips, int count, const char *text)
{
    emu_link_t *l = calloc(1, sizeof *l);
    if (!l) return NULL;
    l->chips = count < LINK_CHIPS ? count : LINK_CHIPS;
    l->active = -INFINITY;
    for (int i = 0; i < l->chips; i++) {
        l->chip[i] = chips[i];
        if (!chips[i]) continue;
        l->zero[i] = emu_time_us(chips[i]);
        chips[i]->gpio.linked = 0;
    }
    int chip, pin, used;
    while (*text && l->joins < LINK_JOINS) {                /* "0:1=1:0 0:4=1:18=2:4" */
        join_t *j = &l->join[l->joins];
        while (sscanf(text, "%d:%d%n", &chip, &pin, &used) == 2) {
            if (chip >= 0 && chip < l->chips && chips[chip] && pin >= 0 && pin < emu_pins(chips[chip]) && j->n < LINK_PINS) {
                j->at[j->n].chip = (uint8_t)chip; j->at[j->n++].pin = (uint8_t)pin;
                chips[chip]->gpio.linked |= PIN(pin);
            }
            text += used;
            if (*text != '=') break;
            text++;
        }
        if (j->n > 1) l->joins++; else j->n = 0;
        while (*text && *text != ' ') text++;
        while (*text == ' ') text++;
    }
    for (int i = 0; i < l->chips; i++) {
        emu_t *e = chips[i];
        if (!e) continue;
        e->gpio.link_drive &= e->gpio.linked;
        memset(e->gpio.link_seen, 0xff, sizeof e->gpio.link_seen);
        e->gpio_dirty = true;
        gpio_update(e);
    }
    return l;
}

void emu_unlink(emu_link_t *l)
{
    for (int i = 0; l && i < l->chips; i++) if (l->chip[i]) { l->chip[i]->gpio.linked = l->chip[i]->gpio.link_drive = 0; l->chip[i]->gpio_dirty = true; }
    free(l);
}

/* The level of every wire. Low wins, so that open lines work. A pin that a part on the board drives counts as driven. */
static void settle(emu_link_t *l)
{
    for (int k = 0; k < l->joins; k++) {
        join_t *j = &l->join[k];
        bool low = false, high = false, up = false, outside = false, level = false;
        for (int i = 0; i < j->n; i++) {
            emu_t *e = l->chip[j->at[i].chip];
            int pin = j->at[i].pin;
            pins_t b = PIN(pin);
            if (e->gpio.oe & b) { if (e->gpio.out & b) high = true; else low = true; }
            else if (e->gpio.ext_drive & b) {
                bool on = (e->gpio.ext_level & b) != 0;
                if (!on && emu_device_owns(e, pin)) low = true;
                else { outside = true; level |= on; }
            }
            if ((e->gpio.pads[pin] & 0x0c) == 0x08) up = true;
        }
        int now = low ? 0 : high ? 1 : outside ? level : up ? 1 : -1;
        for (int i = 0; i < j->n; i++) {
            emu_t *e = l->chip[j->at[i].chip];
            pins_t b = PIN(j->at[i].pin), drive = now < 0 ? 0 : b, set = now > 0 ? b : 0;
            if ((e->gpio.link_drive & b) == drive && (e->gpio.link_level & b) == set) continue;
            e->gpio.link_drive = (e->gpio.link_drive & ~b) | drive;
            e->gpio.link_level = (e->gpio.link_level & ~b) | set;
            e->gpio_dirty = true;
        }
    }
}

static bool held(emu_link_t *l) { for (int i = 0; i < l->chips; i++) if (l->chip[i] && l->chip[i]->held) return true; return false; }

/* When one is held by the debugger, time stands still for all. */
void emu_link_run(emu_link_t *l, double us)
{
    if (held(l)) return;
    l->now += us;
    for (int i = 0; i < l->chips; i++) if (l->chip[i]) l->chip[i]->link_changed = true;          /* the outside may have changed */
    if (!l->joins) for (int i = 0; i < l->chips; i++) if (l->chip[i]) emu_advance(l->chip[i], l->now + l->zero[i]);
    while (l->joins) {
        bool changed = false;
        for (int i = 0; i < l->chips; i++) if (l->chip[i] && l->chip[i]->link_changed) { l->chip[i]->link_changed = false; changed = true; }
        if (changed) settle(l);
        int next = -1;
        double first = l->now, limit = l->now;
        for (int i = 0; i < l->chips; i++) if (l->chip[i]) {
            double t = emu_time_us(l->chip[i]) - l->zero[i];
            if (t < first && t < l->now - ROUNDING) { first = t; next = i; }
        }
        if (next < 0) break;
        double window = first < l->active ? BUSY_US : QUIET_US;
        for (int i = 0; i < l->chips; i++) {
            if (i == next || !l->chip[i]) continue;
            double t = emu_time_us(l->chip[i]) - l->zero[i], quiet = emu_quiet_until(l->chip[i]) - l->zero[i];
            limit = fmin(limit, fmax(fmax(t, first) + window, quiet));
        }
        emu_advance(l->chip[next], limit + l->zero[next]);
        if (l->chip[next]->link_changed) l->active = first + ACTIVE_US;
        if (l->chip[next]->held) { l->now = emu_time_us(l->chip[next]) - l->zero[next]; break; }
    }
    for (int i = 0; i < l->chips; i++) if (l->chip[i]) emu_devices_tick(l->chip[i], true);
}
