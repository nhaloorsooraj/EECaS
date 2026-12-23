/*
 * wire.h - one chip on a real two-wire bus (I2C, TWI), bit by bit: the clock and data lines are only pulled low or let go.
 * Used by engines/avr, and by pico/i2c.c for a bus that is joined to another board.
 *
 * As master: wire_begin() starts one operation, wire_step() is called when `at` is reached, and returns true when it is done.
 * As target: wire_levels() is called after every change of the lines, and returns what happened.
 * After WIRE_ADDRESSED, WIRE_GOT and WIRE_SENT the clock stays low until wire_go_on() or wire_send().
 */
#ifndef WIRE_H
#define WIRE_H
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

enum { WIRE_NONE, WIRE_START, WIRE_BYTE, WIRE_STOP };                                             /* operations of a master */
enum { WIRE_NOTHING, WIRE_ADDRESSED, WIRE_GOT, WIRE_SENT, WIRE_ENDED };                           /* what a target sees */
enum { TARGET_OFF, TARGET_ADDRESS, TARGET_GET, TARGET_SEND };

typedef struct wire {
    bool     low_sda, low_scl;        /* pulled low by this chip */
    /* master */
    int      op, step, bit;
    uint32_t out, in;                 /* nine bits, the last is the acknowledge */
    bool     listen, lost;            /* listen: the other side sends. lost: another master was stronger */
    uint64_t at, half;                /* next step, and half a clock, in the time of the caller */
    /* the bus */
    bool     sda, scl, busy;          /* as last seen. busy: between start and stop */
    /* target */
    int      state, rises;
    uint32_t shift;
    bool     ack, reading, addressed, hold;      /* hold: keep the clock low when it falls after a start */
} wire_t;

static inline void wire_reset(wire_t *w) { memset(w, 0, sizeof *w); w->sda = w->scl = true; }

static inline void wire_begin(wire_t *w, int op, uint64_t now, uint64_t half)
{
    w->op = op; w->step = 0; w->bit = 8; w->in = 0; w->half = half; w->lost = false;
    w->at = now + half / 4;
}
/* byte: what to send. For listen, `ack` is our answer to what comes. */
static inline void wire_byte(wire_t *w, uint8_t byte, bool listen, bool ack, uint64_t now, uint64_t half)
{
    wire_begin(w, WIRE_BYTE, now, half);
    w->listen = listen;
    w->out = listen ? (0x1feu | !ack) : ((uint32_t)byte << 1 | 1);
}
static inline uint8_t wire_in(const wire_t *w) { return (uint8_t)(w->in >> 1); }
static inline bool    wire_acked(const wire_t *w) { return !(w->in & 1); }

static inline bool wire_step(wire_t *w, uint64_t now)
{
    if (!w->op || now < w->at) return false;
    uint64_t half = w->half;
    switch (w->op) {
    case WIRE_START:
        if (w->step == 0) { w->low_sda = false; w->step = 1; w->at = now + half; }
        else if (w->step == 1) { w->low_scl = false; w->step = 2; w->at = now + 1; }
        else if (w->step == 2) {                             /* free lines: it is our turn */
            if (!w->scl || !w->sda || (w->busy && !w->bit)) { w->at = now + half / 4; return false; }
            w->step = 3; w->at = now + half;
        } else if (w->step == 3) {
            if (!w->sda || !w->scl) { w->step = 2; return false; }                             /* another master was first */
            w->low_sda = true; w->step = 4; w->at = now + half;
        } else { w->low_scl = true; w->op = WIRE_NONE; return true; }
        return false;
    case WIRE_BYTE:
        if (w->step == 0) { w->low_sda = !(w->out >> w->bit & 1); w->step = 1; w->at = now + half - half / 4; }
        else if (w->step == 1) { w->low_scl = false; w->step = 2; w->at = now + 1; }
        else if (w->step == 2) {
            if (!w->scl) { w->at = now + half / 8 + 1; return false; }                         /* the target needs time */
            w->step = 3; w->at = now + half;
        } else {
            bool ours = w->listen == (w->bit == 0);
            w->in = w->in << 1 | w->sda;
            if (ours && (w->out >> w->bit & 1) && !w->sda) {
                w->lost = true; w->low_sda = w->low_scl = false; w->op = WIRE_NONE;
                return true;
            }
            w->low_scl = true;
            if (w->bit-- == 0) { w->op = WIRE_NONE; return true; }
            w->step = 0; w->at = now + half / 4;
        }
        return false;
    case WIRE_STOP:
        if (w->step == 0) { w->low_sda = true; w->step = 1; w->at = now + half; }
        else if (w->step == 1) { w->low_scl = false; w->step = 2; w->at = now + 1; }
        else if (w->step == 2) {
            if (!w->scl) { w->at = now + half / 8 + 1; return false; }
            w->step = 3; w->at = now + half;
        } else if (w->step == 3) { w->low_sda = false; w->step = 4; w->at = now + half; }
        else { w->op = WIRE_NONE; return true; }
        return false;
    }
    return false;
}

static inline void wire_put_bit(wire_t *w) { w->low_sda = !(w->shift >> 7 & 1); w->shift <<= 1; }
static inline void wire_go_on(wire_t *w) { w->low_scl = w->hold = false; }
static inline void wire_send(wire_t *w, uint8_t b) { w->shift = b; wire_put_bit(w); w->low_scl = false; }

/* own, mask: the address of this chip as target, own < 0: none. general: also takes address 0. ack: takes the next byte. */
static inline int wire_levels(wire_t *w, bool sda, bool scl, int own, int mask, bool general, bool ack)
{
    bool sda0 = w->sda, scl0 = w->scl;
    int  what = WIRE_NOTHING;
    w->sda = sda; w->scl = scl;
    if (scl0 && scl && sda0 != sda) {
        what = w->addressed && w->state != TARGET_OFF ? WIRE_ENDED : WIRE_NOTHING;
        w->busy = !sda;
        w->addressed = false;
        w->state = sda || w->op || own < 0 ? TARGET_OFF : TARGET_ADDRESS;
        w->rises = 0; w->shift = 0;
        return what;
    }
    if (w->state == TARGET_OFF || scl0 == scl) return what;
    if (scl) {
        w->rises++;
        if (w->rises == 9) w->ack = w->state == TARGET_SEND ? !sda : w->ack;
        else if (w->state != TARGET_SEND) w->shift = (w->shift << 1 | sda) & 0xff;
        return what;
    }
    if (w->rises == 0 && w->hold) { w->hold = false; w->low_scl = true; }
    if (w->rises == 0) return what;                                                               /* the clock falls after the start */
    if (w->rises < 8) { if (w->state == TARGET_SEND) wire_put_bit(w); return what; }
    if (w->rises == 8) {
        if (w->state == TARGET_ADDRESS) {
            int address = (int)(w->shift >> 1);
            w->ack = ack && (((address ^ own) & ~mask & 0x7f) == 0 || (general && !w->shift));
            w->reading = w->shift & 1;
            if (!w->ack) { w->state = TARGET_OFF; return what; }
        } else if (w->state == TARGET_GET) w->ack = ack;
        w->low_sda = w->state != TARGET_SEND && w->ack;
        return what;
    }
    w->rises = 0;
    w->low_sda = false;
    if (w->state == TARGET_ADDRESS) { w->state = w->reading ? TARGET_SEND : TARGET_GET; w->addressed = true; what = WIRE_ADDRESSED; }
    else if (w->state == TARGET_GET) what = WIRE_GOT;
    else what = WIRE_SENT;
    w->low_scl = true;
    return what;
}
#endif
