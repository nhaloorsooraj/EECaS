/*
 * atmega.c - an AVR chip: runs simavr (simavr/README.md), and joins it to the pins of the board. chips.h says which chips there are.
 *
 * Timers, USARTs, SPI and TWI are here, as more parts of simavr: all serial lines are drawn bit by bit on the pins.
 * What they plan are events: `next` is the cycle of the first one. simavr has a list of its own for its parts.
 * Register names are those of the datasheets.
 */
#include "atmega.h"
#include "chips.h"
#include "usb_host.h"
#include "../../thirdparty/simavr/sim/avr_adc.h"
#include "../../thirdparty/simavr/sim/avr_acomp.h"
#include "../../thirdparty/simavr/sim/avr_eeprom.h"
#include "../../thirdparty/simavr/sim/avr_ioport.h"
#include "../../thirdparty/simavr/sim/sim_core.h"
#include "../rp2040/wire.h"
#include <stdlib.h>
#include <string.h>

/* === CONTROL KNOBS === */
#define VCC      5000                  /* millivolts */
#define WARM     314                   /* millivolts of the temperature sensor: 25 degrees */
#define ENTRY    4                     /* cycles to get into an interrupt, simavr does not count them */

#define NEVER   UINT64_MAX
#define VECTORS (AVR_TIMERS * TIMER_EVENTS + AVR_USARTS * 3 + 2)
#define SPACE   0x140                  /* addresses with registers */

/* Where all chips that have them have them. SPI, TWI: only the ATmega chips. */
enum { SPCR = 0x4c, SPSR, SPDR, SPL = 0x5d, SPH, TWBR = 0xb8, TWSR, TWAR, TWDR, TWCR, TWAMR };
enum { UA, UB, UC, UBRRL = 4, UBRRH, UDR };          /* from the base of a USART */

/* What a register is for: written to `job` for each address. */
enum { NOTHING, T_FLAGS, T_CONTROL, T_MASK, T_COUNT, T_COUNT_HIGH, T_COMPARE, T_COMPARE_HIGH, T_CAPTURE, T_CAPTURE_HIGH, T_TOP, SERIAL, OTHER };

typedef struct {
    uint32_t max;                      /* 0xff, 0x3ff or 0xffff */
    uint32_t count, ocr[3], next_ocr[3];
    bool     down;
    bool     pin[3];                   /* level of the compare outputs */
    uint32_t top;                      /* of the ATmega32U4's timer 4 */
    uint8_t  high;                     /* TEMP of the 16-bit registers */
    uint64_t last;                     /* cycle that `count` is for */
    uint32_t rest;                     /* cycles since the last tick */
} counter_t;

typedef struct {
    uint32_t tx_frame; int tx_left; uint64_t tx_at; bool tx_line, tx_full; uint16_t tx_data, tx_wait;
    int      rx_bit; uint32_t rx_shift; uint64_t rx_at; uint16_t rx_fifo[2]; int rx_count;
} usart_t;

struct atmega {
    avr_t    *core;
    avr_io_t  io;
    const chip_info_t *chip;
    rp2040_t *pins;
    uint8_t  *data;                    /* simavr's registers and memory */
    uint64_t  cycles, next;
    uint32_t  ps;                      /* of one cycle */
    bool      asleep, stopped, check, shown;           /* stopped: the clock of the timers too. shown: the pins are as the registers say */
    avr_irq_t *port[PINS], *volt, *level;
    pins_t    spread[AVR_PORTS][256];  /* the pins of a port, for each value of its register */
    pins_t    exists;
    struct { uint8_t what, unit, part; } job[SPACE];
    struct { avr_int_vector_t v; uint16_t flag; uint8_t mask; bool stays; } vector[VECTORS];     /* stays: only the program takes the flag back */
    int       vectors;
    pins_t    in;                      /* pins as last seen */
    counter_t timer[AVR_TIMERS];
    usart_t   usart[AVR_USARTS];
    uint8_t   typed[1024]; uint32_t typed_from, typed_to; uint64_t typed_at;                      /* what the user typed */
    usb_host_t usb; uint64_t usb_at;
    /* SPI */
    bool      spi_busy, spi_read, sck, mosi, miso, spi_first;
    int       spi_half, spi_bits; uint8_t spi_out, spi_in, spi_got; uint64_t spi_at;
    /* TWI */
    wire_t    wire; bool twi_master, twi_mine;         /* twi_mine: addressed as target */
    double    volts[AVR_ANALOG];
};

static void plan(rp2040_t *p, atmega_t *a);

/* ---------------- pins ---------------------------------------------------- */
static bool high(pins_t pins, int pin) { return pin >= 0 && (pins >> pin & 1); }
static uint32_t core_hz(atmega_t *a) { return (uint32_t)(1000000000000ull / a->ps); }

/* What = 0: PINx, 1: DDRx, 2: PORTx of all ports. */
static pins_t ports(atmega_t *a, int what)
{
    pins_t all = 0;
    for (int i = 0; i < AVR_PORTS && a->chip->port[i].name; i++) all |= a->spread[i][a->data[a->chip->port[i].at + what]];
    return all;
}

static bool spi_on(atmega_t *a) { return a->chip->spi.vector && (a->data[SPCR] & 0x40); }
static bool spi_master(atmega_t *a) { return a->data[SPCR] & 0x10; }
static bool twi_on(atmega_t *a) { return a->chip->twi.vector && (a->data[TWCR] & 4); }

static int output_mode(atmega_t *a, int t, int k);

static void show_pins(rp2040_t *p, atmega_t *a)
{
    const chip_info_t *c = a->chip;
    uint8_t *d = a->data;
    pins_t oe = ports(a, 1), out = ports(a, 2), up = d[c->pull] >> c->pull_bit & 1 ? 0 : out & ~oe;
#define FORCE(pin, drive, level) do { pins_t b_ = PIN(pin); oe = (drive) ? oe | b_ : oe & ~b_; out = (level) ? out | b_ : out & ~b_; } while (0)
    for (int t = 0; t < c->timers; t++) for (int k = 0; k < 3; k++) {
        int pin = c->timer[t].out[k];
        if (pin >= 0 && output_mode(a, t, k)) FORCE(pin, oe >> pin & 1, a->timer[t].pin[k]);
    }
    for (int u = 0; u < c->usarts; u++) {
        uint8_t on = d[c->usart[u].base + UB];
        if (on & 0x08) FORCE(c->usart[u].tx_pin, true, a->usart[u].tx_line);
        if (on & 0x10) oe &= ~PIN(c->usart[u].rx_pin);
    }
    if (spi_on(a)) {
        if (spi_master(a)) { FORCE(c->spi.sck, oe >> c->spi.sck & 1, a->sck); FORCE(c->spi.mosi, oe >> c->spi.mosi & 1, a->mosi); oe &= ~PIN(c->spi.miso); }
        else { oe &= ~(PIN(c->spi.sck) | PIN(c->spi.mosi) | PIN(c->spi.ss)); FORCE(c->spi.miso, (oe >> c->spi.miso & 1) && !high(p->gpio.in, c->spi.ss), a->miso); }
    }
    if (twi_on(a)) { FORCE(c->twi.sda, a->wire.low_sda, 0); FORCE(c->twi.scl, a->wire.low_scl, 0); }
#undef FORCE
    a->shown = true;
    if (up != p->gpio.pulls) for (int i = 0; i < PINS; i++) p->gpio.pads[i] = 0x40u | (uint32_t)(up >> i & 1) << 3;
    if (p->gpio_dirty || oe != p->gpio.oe || out != p->gpio.out || up != p->gpio.pulls) { p->gpio.pulls = up; gpio_set(p, out, oe, up); }
}

/* ---------------- timers -------------------------------------------------- */
static uint32_t prescaler(atmega_t *a, int t)
{
    static const uint16_t by[8] = { 0, 1, 8, 64, 256, 1024, 0, 0 }, by2[8] = { 0, 1, 8, 32, 64, 128, 256, 1024 };
    const chip_timer_t *c = &a->chip->timer[t];
    if (c->kind == TIMER_FAST || c->kind == TIMER_TINY) { int n = a->data[c->kind == TIMER_FAST ? c->b : c->a] & 15; return n ? 1u << (n - 1) : 0; }
    int cs = a->data[c->b] & 7;
    return c->async ? by2[cs] : by[cs];
}

/* Bits of the compare output: 0 off, 1 toggle, 2 clear, 3 set. */
static int output_mode(atmega_t *a, int t, int k)
{
    const chip_timer_t *c = &a->chip->timer[t];
    if (c->kind == TIMER_TINY) return k > 1 ? 0 : a->data[k ? c->b : c->a] >> 4 & 3;
    if (c->kind == TIMER_FAST && k == 2) return a->data[c->b + 1] >> 2 & 3;                                /* OC4D */
    return a->data[c->a] >> (6 - 2 * k) & 3;
}

typedef struct { uint32_t top; bool both, pwm, at_top; } mode_t_;       /* both: counts up and down. at_top: the flag of ICR */
static mode_t_ mode_of(atmega_t *a, int t)
{
    const chip_timer_t *c = &a->chip->timer[t];
    counter_t *n = &a->timer[t];
    uint8_t ra = a->data[c->a], rb = a->data[c->b];
    uint32_t x = n->ocr[0];
    if (c->kind == TIMER_TINY) {                             /* CTC1: ends at OCR1C */
        bool pwm = (ra | rb) & 0x40;
        return (mode_t_){ pwm || ra & 0x80 ? a->data[c->top] : 0xff, false, pwm, false };
    }
    if (c->kind == TIMER_FAST) {
        bool pwm = (ra & 3) || (a->data[c->b + 1] & 1);
        return (mode_t_){ n->top, pwm && (a->data[c->b + 2] & 3) == 1, pwm, false };
    }
    if (c->kind == TIMER_8) switch ((ra & 3) | (rb >> 1 & 4)) {
        case 1: return (mode_t_){ 0xff, true, true, false };
        case 2: return (mode_t_){ x, false, false, false };
        case 3: return (mode_t_){ 0xff, false, true, false };
        case 5: return (mode_t_){ x, true, true, false };
        case 7: return (mode_t_){ x, false, true, false };
        default: return (mode_t_){ 0xff, false, false, false };
    }
    uint32_t icr = a->data[c->icr] | (uint32_t)a->data[c->icr + 1] << 8;
    switch ((ra & 3) | (rb >> 1 & 12)) {
        case 1: return (mode_t_){ 0xff, true, true, false };
        case 2: return (mode_t_){ 0x1ff, true, true, false };
        case 3: return (mode_t_){ 0x3ff, true, true, false };
        case 4: return (mode_t_){ x, false, false, false };
        case 5: return (mode_t_){ 0xff, false, true, false };
        case 6: return (mode_t_){ 0x1ff, false, true, false };
        case 7: return (mode_t_){ 0x3ff, false, true, false };
        case 8: case 10: return (mode_t_){ icr, true, true, false };
        case 9: case 11: return (mode_t_){ x, true, true, false };
        case 12: return (mode_t_){ icr, false, false, true };
        case 14: return (mode_t_){ icr, false, true, true };
        case 15: return (mode_t_){ x, false, true, false };
        default: return (mode_t_){ 0xffff, false, false, false };
    }
}

static int channels(atmega_t *a, int t) { return a->chip->timer[t].ocr[2] ? 3 : 2; }
static void flag(atmega_t *a, int t, int event) { a->data[a->chip->timer[t].flags] |= (uint8_t)(1 << a->chip->timer[t].bit[event]); }

static void compare(atmega_t *a, int t, int k, mode_t_ m)
{
    counter_t *c = &a->timer[t];
    int com = output_mode(a, t, k), kind = a->chip->timer[t].kind;
    flag(a, t, ON_A + k);
    if (m.pwm && com == 1 && kind >= TIMER_FAST) com = 2;                                               /* the second, inverted output is not there */
    if (com == 1) { if (!m.pwm || k == 0) c->pin[k] ^= 1; }
    else if (com && !(m.pwm && !m.both && c->ocr[k] == m.top)) c->pin[k] = (com == 3) != (m.both && c->down);      /* a full PWM has no gap */
}

/* Ticks until something happens, at least 1. */
static uint32_t to_event(counter_t *c, mode_t_ m, int channels)
{
    if (m.both && !c->down && c->count >= m.top) return 1;          /* it turns */
    uint32_t n = c->down ? (c->count ? c->count : 1) : c->count < m.top ? m.top - c->count : c->max - c->count;
    for (int k = 0; k < channels; k++) {
        uint32_t o = c->ocr[k];
        if (c->down ? o < c->count : o > c->count) { uint32_t far = c->down ? c->count - o : o - c->count; if (far < n) n = far; }
    }
    return n ? n : 1;
}

static void tick(atmega_t *a, int t, uint32_t n)
{
    counter_t *c = &a->timer[t];
    int all = channels(a, t);
    while (n) {
        mode_t_ m = mode_of(a, t);
        bool turn = m.both ? !c->down && c->count >= m.top : c->count == m.top || c->count == c->max;
        if (turn && !m.both) {                               /* back to 0 */
            c->count = 0; n--;
            if (m.pwm || m.top == c->max || a->chip->timer[t].kind >= TIMER_FAST) flag(a, t, ON_OVERFLOW);
            if (m.pwm) for (int k = 0; k < all; k++) {
                c->ocr[k] = c->next_ocr[k];
                int com = output_mode(a, t, k);
                if (com >= 2 || (com && a->chip->timer[t].kind >= TIMER_FAST)) c->pin[k] = com != 3;
            }
        } else {
            if (turn) { c->down = true; for (int k = 0; k < all; k++) c->ocr[k] = c->next_ocr[k]; }
            else if (m.both && c->down && !c->count) { c->down = false; flag(a, t, ON_OVERFLOW); }
            uint32_t go = to_event(c, m, all);
            if (go > n) go = n;
            c->count = c->down ? (c->count > go ? c->count - go : 0) : (c->count + go) & c->max;
            n -= go;
        }
        for (int k = 0; k < all; k++) if (c->count == c->ocr[k]) compare(a, t, k, m);
        if (m.at_top && c->count == m.top) flag(a, t, ON_CAPTURE);
    }
}

static void timer_sync(atmega_t *a, int t)
{
    counter_t *c = &a->timer[t];
    uint32_t div = prescaler(a, t);
    if (div && !a->stopped) {
        uint64_t n = a->cycles - c->last + c->rest;
        c->rest = (uint32_t)(n % div);
        tick(a, t, (uint32_t)(n / div));
    }
    c->last = a->cycles;
}

static uint64_t timer_next(atmega_t *a, int t)
{
    uint32_t div = prescaler(a, t);
    counter_t *c = &a->timer[t];
    if (!div || a->stopped) return NEVER;
    bool noticed = a->data[a->chip->timer[t].mask];
    for (int k = 0; !noticed && k < 3; k++) noticed = output_mode(a, t, k) && a->chip->timer[t].out[k] >= 0;
    if (!noticed) return NEVER;
    mode_t_ m = mode_of(a, t);
    bool turn = m.both ? false : c->count == m.top || c->count == c->max;
    return c->last + (uint64_t)(turn ? 1 : to_event(c, m, channels(a, t))) * div - c->rest;
}

/* ---------------- USART --------------------------------------------------- */
static uint8_t *usart_at(atmega_t *a, int u) { return a->data + a->chip->usart[u].base; }
static uint32_t bit_time(const uint8_t *r) { return ((r[UBRRL] | (r[UBRRH] & 15u) << 8) + 1) * (r[UA] & 2 ? 8 : 16); }
static int data_bits(const uint8_t *r) { int n = r[UC] >> 1 & 3; return r[UB] & 4 ? 9 : 5 + n; }
static int parity_of(const uint8_t *r, uint32_t v) { return __builtin_popcount(v & ((1u << data_bits(r)) - 1)) & 1 ? !(r[UC] & 0x10) : (r[UC] & 0x10) != 0; }

static void tx_start(usart_t *s, uint8_t *r, uint64_t when)
{
    int n = data_bits(r), at = 1 + n;
    uint32_t f = (uint32_t)(s->tx_data & ((1u << n) - 1)) << 1;
    if (r[UC] & 0x20) f |= (uint32_t)parity_of(r, s->tx_data) << at++;
    f |= 3u << at;
    s->tx_frame = f;
    s->tx_left = at + (r[UC] & 8 ? 2 : 1);
    s->tx_line = false;
    s->tx_at = when + bit_time(r);
    s->tx_full = false;
    r[UA] |= 0x20;
}

static void rx_store(usart_t *s, uint8_t *r, uint16_t v)
{
    if (s->rx_count == 2) { r[UA] |= 0x08; return; }
    s->rx_fifo[s->rx_count++] = v;
    r[UA] |= 0x80;
}

/* The USB chip of the board is on the first USART, unless the chip has its own USB. */
static bool on_console(atmega_t *a, int u) { return u == 0 && !a->chip->usb; }

static void usart(rp2040_t *p, atmega_t *a, int u)
{
    usart_t *s = &a->usart[u];
    uint8_t *r = usart_at(a, u);
    while (s->tx_left && a->cycles >= s->tx_at) {
        s->tx_frame >>= 1;
        if (--s->tx_left) { s->tx_line = s->tx_frame & 1; s->tx_at += bit_time(r); continue; }
        s->tx_line = true;
        if (on_console(a, u)) rp2040_uart_out(p, 0, (uint8_t)s->tx_data);
        if (s->tx_full) { s->tx_data = s->tx_wait; tx_start(s, r, s->tx_at); }
        else r[UA] |= 0x40;
    }
    if (s->rx_bit >= 0 && a->cycles >= s->rx_at) {
        bool in = high(a->in, a->chip->usart[u].rx_pin);
        int n = data_bits(r), parity = r[UC] & 0x20 ? 1 : 0, b = s->rx_bit++;
        if (!b && in) s->rx_bit = -1;
        else if (b) s->rx_shift |= (uint32_t)in << (b - 1);
        s->rx_at += bit_time(r);
        if (b == n + parity + 1) {
            uint32_t v = s->rx_shift & ((1u << n) - 1);
            rx_store(s, r, (uint16_t)(v | (in ? 0 : 0x1000) | (parity && (int)(s->rx_shift >> n & 1) != parity_of(r, v) ? 0x400 : 0)));
            s->rx_bit = -1;
        }
    }
    if (on_console(a, u) && a->typed_from != a->typed_to && (r[UB] & 0x10) && a->cycles >= a->typed_at && s->rx_bit < 0) {
        rx_store(s, r, a->typed[a->typed_from++ % sizeof a->typed]);
        a->typed_at = a->cycles + 10 * bit_time(r);
    }
}

static int next_typed(void *of) { atmega_t *a = of; return a->typed_from == a->typed_to ? -1 : a->typed[a->typed_from++ % sizeof a->typed]; }
static void usb_print(void *of, uint8_t byte) { rp2040_uart_out(((atmega_t *)of)->pins, 0, byte); }

/* ---------------- SPI ----------------------------------------------------- */
static uint32_t spi_half_time(atmega_t *a)
{
    static const uint8_t by[4] = { 2, 8, 32, 64 };
    uint32_t n = by[a->data[SPCR] & 3];
    return a->data[SPSR] & 1 ? (n > 1 ? n / 2 : 1) : n;
}
static bool spi_bit(atmega_t *a, uint8_t v, int k) { return v >> (a->data[SPCR] & 0x20 ? k : 7 - k) & 1; }
static void spi_take(atmega_t *a, bool in, int k) { a->spi_in |= (uint8_t)(in << (a->data[SPCR] & 0x20 ? k : 7 - k)); }
static void spi_done(atmega_t *a) { a->spi_got = a->spi_in; a->spi_busy = false; a->data[SPSR] |= 0x80; a->spi_read = false; }

static void spi_clock(atmega_t *a)
{
    while (a->spi_busy && spi_master(a) && a->cycles >= a->spi_at) {
        int  k = a->spi_half / 2;
        bool second = a->spi_half & 1, late = a->data[SPCR] & 4, idle = a->data[SPCR] & 8;
        a->sck = second ? idle : !idle;
        if (second == late) spi_take(a, high(a->in, a->chip->spi.miso), k);
        else if (late) a->mosi = spi_bit(a, a->spi_out, k);
        else if (k < 7) a->mosi = spi_bit(a, a->spi_out, k + 1);
        a->spi_at += spi_half_time(a);
        if (++a->spi_half == 16) spi_done(a);
    }
}

static void spi_target(atmega_t *a, pins_t was, pins_t now)
{
    bool late = a->data[SPCR] & 4, idle = a->data[SPCR] & 8;
    int ss = a->chip->spi.ss, sck = a->chip->spi.sck;
    if (high(was ^ now, ss)) { a->spi_bits = 0; a->spi_in = 0; a->miso = spi_bit(a, a->spi_out, 0); }
    if (high(now, ss) || !high(was ^ now, sck)) return;
    bool leading = high(now, sck) != idle;
    if (leading != late) {
        spi_take(a, high(now, a->chip->spi.mosi), a->spi_bits);
        if (++a->spi_bits < 8) return;
        a->spi_out = a->spi_in;                              /* what came goes out again, if the program writes nothing */
        spi_done(a);
        a->spi_bits = 0; a->spi_in = 0;
        a->spi_first = true;
    } else { a->miso = spi_bit(a, a->spi_out, a->spi_bits); a->spi_first = false; }
}

/* ---------------- TWI ----------------------------------------------------- */
static uint64_t twi_half(atmega_t *a) { return 8 + ((uint64_t)a->data[TWBR] << 2 * (a->data[TWSR] & 3)); }
static void twi_status(atmega_t *a, uint8_t s) { a->data[TWSR] = (uint8_t)(s | (a->data[TWSR] & 3)); a->data[TWCR] |= 0x80; }

static void twi_control(atmega_t *a, uint8_t v)
{
    uint8_t *d = a->data, was = d[TWCR];
    wire_t *w = &a->wire;
    d[TWCR] = (uint8_t)((v & 0x75) | (v & 0x80 ? 0 : was & 0x80));
    if (!(v & 4)) { bool sda = w->sda, scl = w->scl; wire_reset(w); w->sda = sda; w->scl = scl; a->twi_master = a->twi_mine = false; return; }
    if (!(was & 4)) { w->sda = high(a->in, a->chip->twi.sda); w->scl = high(a->in, a->chip->twi.scl); }       /* the lines changed while nobody looked */
    if (!(v & 0x80)) return;
    bool sta = v & 0x20, sto = v & 0x10, ack = v & 0x40;
    if (a->twi_mine) {                                       /* as target: the clock was held for the program */
        if (w->state == TARGET_SEND && w->ack) wire_send(w, d[TWDR]);
        else { wire_go_on(w); if (w->state == TARGET_SEND) { w->state = TARGET_OFF; w->addressed = false; } }
        if (w->state == TARGET_OFF) a->twi_mine = false;
        if (sto) d[TWCR] &= (uint8_t)~0x10;
        if (sta && !a->twi_mine) wire_begin(w, WIRE_START, a->cycles, twi_half(a)), w->bit = 0;
        return;
    }
    if (sto) {
        if (a->twi_master) wire_begin(w, WIRE_STOP, a->cycles, twi_half(a));
        else { d[TWCR] &= (uint8_t)~0x10; w->low_sda = w->low_scl = false; }
    } else if (!a->twi_master && (w->low_scl || w->hold)) { wire_go_on(w); if (sta) { wire_begin(w, WIRE_START, a->cycles, twi_half(a)); w->bit = 0; } }
    else if (sta) { wire_begin(w, WIRE_START, a->cycles, twi_half(a)); w->bit = a->twi_master; }     /* w->bit: the bus is ours already */
    else if (a->twi_master) {
        uint8_t s = d[TWSR] & 0xf8;
        bool listen = s == 0x40 || s == 0x50;
        wire_byte(w, d[TWDR], listen, ack, a->cycles, twi_half(a));
    }
}

static void twi_clock(atmega_t *a)
{
    uint8_t *d = a->data, s = d[TWSR] & 0xf8;
    wire_t *w = &a->wire;
    int op = w->op;
    if (!wire_step(w, a->cycles)) return;
    if (op == WIRE_START) { twi_status(a, a->twi_master ? 0x10 : 0x08); a->twi_master = true; }
    else if (op == WIRE_STOP) {
        a->twi_master = false;
        d[TWCR] &= (uint8_t)~0x10;
        d[TWSR] = (uint8_t)(0xf8 | (d[TWSR] & 3));
        if (d[TWCR] & 0x20) { wire_begin(w, WIRE_START, a->cycles, twi_half(a)); w->bit = 0; }
    } else if (w->lost) { a->twi_master = false; twi_status(a, 0x38); }
    else if (w->listen) { d[TWDR] = wire_in(w); twi_status(a, d[TWCR] & 0x40 ? 0x50 : 0x58); }
    else if (s == 0x08 || s == 0x10) twi_status(a, (uint8_t)(d[TWDR] & 1 ? (wire_acked(w) ? 0x40 : 0x48) : wire_acked(w) ? 0x18 : 0x20));
    else twi_status(a, wire_acked(w) ? 0x28 : 0x30);
}

static void twi_lines(atmega_t *a, pins_t now)
{
    uint8_t *d = a->data;
    wire_t *w = &a->wire;
    bool ack = d[TWCR] & 0x40;
    int what = wire_levels(w, high(now, a->chip->twi.sda), high(now, a->chip->twi.scl), a->twi_master ? -1 : d[TWAR] >> 1, d[TWAMR] >> 1, d[TWAR] & 1, ack);
    switch (what) {
    case WIRE_ADDRESSED: a->twi_mine = true; twi_status(a, w->reading ? 0xa8 : w->shift ? 0x60 : 0x70); break;
    case WIRE_GOT:       d[TWDR] = (uint8_t)w->shift; twi_status(a, w->ack ? 0x80 : 0x88); if (!w->ack) w->state = TARGET_OFF; break;
    case WIRE_SENT:      twi_status(a, w->ack ? 0xb8 : 0xc0); break;
    case WIRE_ENDED:     a->twi_mine = false; twi_status(a, 0xa0); w->hold = w->busy; break;       /* started again: wait for the program */
    default: break;
    }
}

/* ---------------- registers ----------------------------------------------- */
static uint8_t read_io(avr_t *core, avr_io_addr_t at, void *param)
{
    atmega_t *a = param;
    uint8_t *d = a->data;
    int unit = a->job[at].unit;
    const chip_timer_t *t = &a->chip->timer[unit];
    counter_t *c = &a->timer[unit];
    a->cycles = core->cycle;
    switch (a->job[at].what) {
    case T_FLAGS: for (int i = 0; i < a->chip->timers; i++) if (a->chip->timer[i].flags == at) timer_sync(a, i); return d[at];
    case T_COUNT: timer_sync(a, unit); c->high = (uint8_t)(c->count >> 8); if (t->kind == TIMER_FAST) d[at + 1] = c->high; return (uint8_t)c->count;
    case T_CAPTURE: c->high = d[at + 1]; return d[at];
    case T_COUNT_HIGH: case T_CAPTURE_HIGH: return c->high;
    case SERIAL: {
        usart_t *s = &a->usart[unit];
        uint8_t *r = usart_at(a, unit);
        switch (a->job[at].part) {
        case UA: return (uint8_t)((d[at] & 0xe3) | (s->rx_count ? (s->rx_fifo[0] >> 8 & 0x14) : 0) | (d[at] & 8));
        case UB: return (uint8_t)((d[at] & 0xfd) | (s->rx_count ? s->rx_fifo[0] >> 7 & 2 : 0));
        case UDR: {
            uint8_t v = (uint8_t)s->rx_fifo[0];
            if (s->rx_count) { s->rx_fifo[0] = s->rx_fifo[1]; if (!--s->rx_count) r[UA] &= 0x7f; r[UA] &= (uint8_t)~8; }
            a->check = true;
            return v;
        }
        default: return d[at];
        }
    }
    default: break;
    }
    if (at == SPSR) { if (d[SPSR] & 0x80) a->spi_read = true; return d[SPSR]; }
    if (at == SPDR) { if (a->spi_read) { d[SPSR] &= 0x3f; a->spi_read = false; } a->check = true; return a->spi_got; }
    return d[at];
}

/* What is on the wires, also where a timer or a serial line drives the pin. simavr would answer with PORT. */
static uint8_t read_pins(avr_t *core, avr_io_addr_t at, void *param)
{
    atmega_t *a = param;
    const int8_t *pin = a->chip->port[a->job[at].unit].pin;
    uint8_t v = 0;
    (void)core;
    for (int i = 0; i < 8; i++) v |= (uint8_t)(high(a->pins->gpio.in, pin[i]) << i);
    return v;
}

static void write_compare(atmega_t *a, int t, int k, uint32_t v)
{
    timer_sync(a, t);
    a->timer[t].next_ocr[k] = v;
    if (!mode_of(a, t).pwm) a->timer[t].ocr[k] = v;
}

static void write_timer(rp2040_t *p, atmega_t *a, uint16_t at, uint8_t v)
{
    uint8_t *d = a->data;
    int n = a->job[at].unit, k = a->job[at].part;
    const chip_timer_t *t = &a->chip->timer[n];
    counter_t *c = &a->timer[n];
    uint32_t whole = v | (uint32_t)(t->kind == TIMER_16 ? c->high : t->kind == TIMER_FAST ? d[t->count + 1] & 3 : 0) << 8;
    switch (a->job[at].what) {
    case T_FLAGS: for (int i = 0; i < a->chip->timers; i++) if (a->chip->timer[i].flags == at) timer_sync(a, i); d[at] &= (uint8_t)~v; break;
    case T_CONTROL:
        timer_sync(a, n);
        d[at] = v;
        if (!mode_of(a, n).pwm) for (int i = 0; i < 3; i++) c->ocr[i] = c->next_ocr[i];
        if (!mode_of(a, n).both) c->down = false;
        show_pins(p, a);
        break;
    case T_MASK: for (int i = 0; i < a->chip->timers; i++) if (a->chip->timer[i].mask == at) timer_sync(a, i); d[at] = v; break;
    case T_COUNT: timer_sync(a, n); c->count = whole; break;
    case T_COMPARE_HIGH: d[at] = v; c->high = v; return;
    case T_COUNT_HIGH: case T_CAPTURE_HIGH: c->high = v; return;
    case T_COMPARE: d[at] = v; write_compare(a, n, k, whole); break;
    case T_CAPTURE: timer_sync(a, n); d[at] = v; d[at + 1] = c->high; break;
    case T_TOP: timer_sync(a, n); d[at] = v; c->top = whole; break;
    default: break;
    }
    plan(p, a);
}

static void write_usart(rp2040_t *p, atmega_t *a, uint16_t at, uint8_t v)
{
    int u = a->job[at].unit;
    usart_t *s = &a->usart[u];
    uint8_t *r = usart_at(a, u), was = r[a->job[at].part];
    switch (a->job[at].part) {
    case UA: r[UA] = (uint8_t)((was & 0xbc & ~(v & 0x40)) | (was & 0x40 & ~v) | (v & 3)); break;
    case UB:
        r[UB] = v;
        if (!(v & 0x10)) { s->rx_bit = -1; s->rx_count = 0; r[UA] &= 0x63; }
        show_pins(p, a);
        break;
    case UDR:
        if (!(r[UB] & 8) || s->tx_full) break;
        s->tx_wait = (uint16_t)(v | (r[UB] & 1) << 8);
        if (s->tx_left) { s->tx_full = true; r[UA] &= (uint8_t)~0x20; }
        else { s->tx_data = s->tx_wait; tx_start(s, r, a->cycles); show_pins(p, a); }
        break;
    default: r[a->job[at].part] = v; return;
    }
    plan(p, a);
}

static void write_io(avr_t *core, avr_io_addr_t at, uint8_t v, void *param)
{
    atmega_t *a = param;
    rp2040_t *p = a->pins;
    uint8_t *d = a->data, was = d[at];
    a->cycles = core->cycle;
    a->check = true;
    if (a->job[at].what == SERIAL) { write_usart(p, a, at, v); return; }
    if (a->job[at].what != OTHER) { write_timer(p, a, at, v); return; }
    if (at == a->chip->clock) {
        if (was & 0x80) { d[at] = v & 15; a->ps = a->chip->ps << (v & 15); core->frequency = core_hz(a); } else d[at] = v & 0x8f;
        plan(p, a);
        return;
    }
    if (at == a->chip->pull) { d[at] = v; show_pins(p, a); return; }
    switch (at) {
    case SPCR:
        d[at] = v;
        if (!a->spi_busy) a->sck = v & 8;
        show_pins(p, a);
        break;
    case SPSR: d[at] = (uint8_t)((was & 0xc0) | (v & 1)); break;
    case SPDR:
        if (a->spi_read) { d[SPSR] &= 0x3f; a->spi_read = false; }
        if (!(d[SPCR] & 0x40)) break;
        if (!spi_master(a)) { if (a->spi_bits == 0) { a->spi_out = v; if (!a->spi_first || !(d[SPCR] & 4)) a->miso = spi_bit(a, v, 0); show_pins(p, a); } else d[SPSR] |= 0x40; break; }
        if (a->spi_busy) { d[SPSR] |= 0x40; break; }
        a->spi_out = v; a->spi_in = 0; a->spi_half = 0; a->spi_busy = true;
        if (!(d[SPCR] & 4)) a->mosi = spi_bit(a, v, 0);
        a->spi_at = a->cycles + spi_half_time(a);
        show_pins(p, a);
        break;
    case TWCR: twi_control(a, v); show_pins(p, a); break;
    case TWSR: d[at] = (uint8_t)((was & 0xf8) | (v & 3)); break;
    default: d[at] = v; return;
    }
    plan(p, a);
}

/* A single bit of a TIFR: the others stay as they are. */
static int write_flag(avr_t *core, uint8_t bit, uint8_t v, void *param)
{
    atmega_t *a = core->custom.data;
    uint16_t at = (uint16_t)(intptr_t)param;
    a->cycles = core->cycle;
    for (int i = 0; i < a->chip->timers; i++) if (a->chip->timer[i].flags == at) timer_sync(a, i);
    if (v) a->data[at] &= (uint8_t)~(1 << bit);
    a->check = true;
    return 1;
}

/* ---------------- what happens by itself ---------------------------------- */
/* Tells simavr's ports about the lines that others drive. Its own outputs it knows. */
static void feed_ports(rp2040_t *p, atmega_t *a)
{
    pins_t in = p->gpio.in, wrong = (in ^ ports(a, 0)) & ~ports(a, 1) & a->exists;
    if (!wrong) return;
    for (int k = 0; k < AVR_PORTS && a->chip->port[k].name; k++) for (int b = 0; b < 8; b++) {
        int i = a->chip->port[k].pin[b];
        if (!high(wrong, i)) continue;
        uint32_t level = high(in, i);
        if (a->port[i]->value != level) avr_raise_irq(a->port[i], level);
        else a->data[a->chip->port[k].at] ^= (uint8_t)(1 << b);
        for (int n = 0; n < 2; n++) if (i == a->chip->compare[n]) avr_raise_irq(a->level + ACOMP_IRQ_AIN0 + n, level * VCC);
    }
}

static void look_at_pins(rp2040_t *p, atmega_t *a)
{
    const chip_info_t *chip = a->chip;
    uint8_t *d = a->data;
    for (int guard = 0; guard < 4; guard++) {
        if (p->gpio_dirty) gpio_update(p);
        pins_t was = a->in, now = p->gpio.in, changed = was ^ now;
        feed_ports(p, a);
        if (!changed) return;
        a->in = now;
        a->check = true;
        for (int u = 0; u < chip->usarts; u++) {
            usart_t *s = &a->usart[u];
            int pin = chip->usart[u].rx_pin;
            if (high(changed & ~now, pin) && s->rx_bit < 0 && (usart_at(a, u)[UB] & 0x10)) { s->rx_bit = 0; s->rx_shift = 0; s->rx_at = a->cycles + bit_time(usart_at(a, u)) / 2; }
        }
        if (spi_on(a) && !spi_master(a)) spi_target(a, was, now);
        else if (spi_on(a) && !high(ports(a, 1) | now, chip->spi.ss)) { d[SPCR] &= (uint8_t)~0x10; d[SPSR] |= 0x80; }
        if (twi_on(a) && (high(changed, chip->twi.sda) || high(changed, chip->twi.scl))) twi_lines(a, now);
        for (int t = 0; t < chip->timers; t++) {
            const chip_timer_t *c = &chip->timer[t];
            int cs = d[c->b] & 7;
            if (cs >= 6 && high(changed, c->clock) && high(now, c->clock) == (cs == 7)) tick(a, t, 1);              /* it counts a pin */
            if (high(changed, c->capture) && high(now, c->capture) == (d[c->b] >> 6 & 1)) {
                timer_sync(a, t);
                d[c->icr] = (uint8_t)a->timer[t].count; d[c->icr + 1] = (uint8_t)(a->timer[t].count >> 8);
                flag(a, t, ON_CAPTURE);
            }
        }
        show_pins(p, a);
        plan(p, a);
    }
}

/* simavr asks for the voltage when it starts to measure. */
static void measure(struct avr_irq_t *irq, uint32_t value, void *param)
{
    atmega_t *a = param;
    union { avr_adc_mux_t mux; uint32_t v; } what = { .v = value };
    (void)irq;
    if (what.mux.kind != ADC_MUX_SINGLE || what.mux.src >= AVR_ANALOG) return;
    int i = (int)what.mux.src;
    double v = a->volts[i];
    if (v < 0) v = high(a->pins->gpio.in, a->chip->analog[i]) ? VCC / 1e3 : 0;
    avr_raise_irq(a->volt + ADC_IRQ_ADC0 + i, (uint32_t)(v * 1e3 + 0.5));
}

static void events(rp2040_t *p, atmega_t *a)
{
    for (int t = 0; t < a->chip->timers; t++) if (timer_next(a, t) <= a->cycles) timer_sync(a, t);
    for (int u = 0; u < a->chip->usarts; u++) usart(p, a, u);
    if (a->spi_busy) spi_clock(a);
    if (a->wire.op) twi_clock(a);
    if (a->chip->usb && a->cycles >= a->usb_at) a->usb_at = a->cycles + usb_host_run(&a->usb, a->core, next_typed, usb_print, a) * (1000000ull / a->ps);
    a->check = true;
    show_pins(p, a);
    plan(p, a);
}

static inline uint64_t first(uint64_t x, uint64_t y) { return x < y ? x : y; }
static void plan(rp2040_t *p, atmega_t *a)
{
    (void)p;
    uint64_t n = a->chip->usb ? a->usb_at : NEVER;
    for (int t = 0; t < a->chip->timers; t++) n = first(n, timer_next(a, t));
    for (int u = 0; u < a->chip->usarts; u++) {
        usart_t *s = &a->usart[u];
        if (s->tx_left) n = first(n, s->tx_at);
        if (s->rx_bit >= 0) n = first(n, s->rx_at);
        if (on_console(a, u) && a->typed_from != a->typed_to && (usart_at(a, u)[UB] & 0x10)) n = first(n, a->typed_at > a->cycles ? a->typed_at : a->cycles + bit_time(usart_at(a, u)));
    }
    if (a->spi_busy && spi_master(a)) n = first(n, a->spi_at);
    if (a->wire.op) n = first(n, a->wire.at);
    a->next = n;
}

/* ---------------- interrupts ---------------------------------------------- */
/* Tells simavr which of ours wait. */
static void raise_ours(atmega_t *a)
{
    a->check = false;
    for (int i = 0; i < a->vectors; i++) {
        avr_int_vector_t *v = &a->vector[i].v;
        bool on = a->data[a->vector[i].flag] & a->vector[i].mask && avr_regbit_get(a->core, v->enable);
        if (on && !v->pending) avr_raise_interrupt(a->core, v);
        else if (!on && v->pending) avr_clear_sticky_interrupt(a->core, v);
    }
}

static void taken(struct avr_irq_t *irq, uint32_t value, void *param)
{
    atmega_t *a = param;
    for (int i = 0; i < a->vectors; i++) if (irq == &a->vector[i].v.irq[AVR_INT_IRQ_RUNNING] && value && !a->vector[i].stays) a->data[a->vector[i].flag] &= (uint8_t)~a->vector[i].mask;
    a->check = true;
}

static void add_vector(atmega_t *a, uint8_t vector, uint16_t enable, int bit, uint16_t flag, int mask, bool stays)
{
    if (!vector) return;
    int i = a->vectors++;
    a->vector[i].flag = flag; a->vector[i].mask = (uint8_t)mask; a->vector[i].stays = stays;
    a->vector[i].v = (avr_int_vector_t){ .vector = vector, .enable = AVR_IO_REGBIT(enable, bit) };
    avr_register_vector(a->core, &a->vector[i].v);
    avr_irq_register_notify(&a->vector[i].v.irq[AVR_INT_IRQ_RUNNING], taken, a);
}

/* ---------------- processor ----------------------------------------------- */
static atmega_t *of(rp2040_t *p) { return p->avr; }

static uint64_t simavr_next(atmega_t *a) { return a->core->cycle_timers.timer ? a->core->cycle_timers.timer->when : NEVER; }

static void unknown(struct avr_irq_t *irq, uint32_t value, void *param)
{
    atmega_t *a = param;
    (void)irq;
    rp2040_stop(a->pins, 1, "unknown instruction %04x at %04x", (unsigned)value, (unsigned)a->core->pc);
    a->core->state = cpu_Stopped;
}

void atmega_run(rp2040_t *p, double until_us)
{
    atmega_t *a = of(p);
    avr_t *c = a->core;
    uint64_t end = (uint64_t)(until_us * 1e6) + 1;             /* rounded down it would never be reached */
    look_at_pins(p, a);
    while (p->time_ps < end && !p->yield && !p->stop) {
        uint64_t before = c->cycle;
        if (p->watch && c->state == cpu_Running && p->watch(p, 0, c->pc)) { p->held = p->yield = true; break; }
        if (c->state == cpu_Running) c->pc = avr_run_one(c);                                   /* one instruction: run_cycle_limit stays 1 */
        else if (c->state == cpu_Sleeping) {
            if (!a->asleep) { a->asleep = true; for (int t = 0; t < a->chip->timers; t++) timer_sync(a, t); a->stopped = (a->data[a->chip->sleep] >> a->chip->sleep_bit & (a->chip->sleep == a->chip->pull ? 3 : 7)) > 1; plan(p, a); }
            uint64_t left = (end - p->time_ps) / a->ps + 1, next = first(a->next, simavr_next(a));
            c->cycle = first(next > c->cycle ? next : c->cycle + 1, c->cycle + left);
        } else { if (!p->stop) rp2040_stop(p, 1, "the program ran out of its memory at %04x", (unsigned)c->pc); break; }
        a->cycles = c->cycle;
        p->time_ps += (c->cycle - before) * a->ps;
        if (simavr_next(a) <= c->cycle) { avr_cycle_timer_process(c); a->check = true; }        /* the watchdog may start everything anew here */
        if (a->cycles >= a->next) events(p, a);
        if (!a->shown) show_pins(p, a);
        if (p->gpio_dirty || p->gpio.in != a->in) look_at_pins(p, a);
        if (a->check) raise_ours(a);
        if (a->asleep && c->state == cpu_Running) {
            a->asleep = false;
            if (a->stopped) { a->stopped = false; for (int t = 0; t < a->chip->timers; t++) a->timer[t].last = c->cycle; plan(p, a); }
        }
        if (c->interrupt_state && c->sreg[S_I]) {
            avr_service_interrupts(c);
            if (!c->sreg[S_I]) { c->cycle += ENTRY; p->time_ps += (uint64_t)ENTRY * a->ps; }
        }
    }
}

/* ---------------- life ---------------------------------------------------- */
static void changed_port(struct avr_irq_t *irq, uint32_t value, void *param) { (void)irq; (void)value; ((atmega_t *)param)->shown = false; }

/* A part of simavr is reset. */
static void reset_parts(avr_io_t *io)
{
    atmega_t *a = io->avr->custom.data;
    const chip_info_t *c = a->chip;
    rp2040_t *p = a->pins;
    a->ps = c->ps;
    a->core->frequency = core_hz(a);
    a->cycles = 0; a->asleep = a->stopped = false; a->check = true; a->shown = false;
    memset(a->timer, 0, sizeof a->timer);
    for (int t = 0; t < c->timers; t++) {
        int kind = c->timer[t].kind;
        a->timer[t].max = kind == TIMER_16 ? 0xffff : kind == TIMER_FAST ? 0x3ff : 0xff;
        a->timer[t].top = 0xff;
        if (kind >= TIMER_FAST) a->data[c->timer[t].top] = 0xff;
    }
    memset(a->usart, 0, sizeof a->usart);
    for (int u = 0; u < c->usarts; u++) { usart_at(a, u)[UA] = 0x20; usart_at(a, u)[UC] = 6; a->usart[u].tx_line = true; a->usart[u].rx_bit = -1; }
    if (c->twi.vector) { a->data[TWSR] = 0xf8; a->data[TWDR] = 0xff; a->data[TWAR] = 0xfe; }
    a->typed_from = a->typed_to = 0; a->typed_at = 0;
    memset(&a->usb, 0, sizeof a->usb); a->usb_at = 0;
    a->spi_busy = a->spi_read = a->sck = a->mosi = a->miso = false; a->spi_bits = 0;
    wire_reset(&a->wire); a->twi_master = a->twi_mine = false;
    for (int k = 0; k < AVR_PORTS && c->port[k].name; k++) {                               /* its registers are 0 again, and so must be what it sent last */
        avr_irq_t *port = avr_io_getirq(a->core, AVR_IOCTL_IOPORT_GETIRQ(c->port[k].name), 0);
        for (int i = 0; i < IOPORT_IRQ_COUNT; i++) port[i].value = 0;
        avr_irq_register_notify(port + IOPORT_IRQ_DIRECTION_ALL, changed_port, a);
        avr_irq_register_notify(port + IOPORT_IRQ_REG_PORT, changed_port, a);
    }
    avr_raise_irq(a->volt + ADC_IRQ_TEMP, WARM);
    p->gpio_dirty = true;
    show_pins(p, a);
    a->in = p->gpio.in;
    a->wire.sda = high(a->in, c->twi.sda); a->wire.scl = high(a->in, c->twi.scl);
    feed_ports(p, a);
    plan(p, a);
}

static void own(atmega_t *a, uint16_t at, int what, int unit, int part, bool reads)
{
    a->job[at].what = (uint8_t)what; a->job[at].unit = (uint8_t)unit; a->job[at].part = (uint8_t)part;
    if (reads) avr_register_io_read(a->core, at, read_io, a);
    avr_register_io_write(a->core, at, write_io, a);
}

static void own_timer(atmega_t *a, int t)
{
    const chip_timer_t *c = &a->chip->timer[t];
    if (!a->job[c->flags].what) {                            /* two timers of the ATtiny85 share them */
        own(a, c->flags, T_FLAGS, t, 0, true);
        if (c->flags < 0x40) avr_register_io_bit_write(a->core, c->flags, write_flag, (void *)(intptr_t)c->flags);
        own(a, c->mask, T_MASK, t, 0, false);
    }
    own(a, c->a, T_CONTROL, t, 0, false);
    own(a, c->b, T_CONTROL, t, 0, false);
    if (c->kind == TIMER_FAST) { own(a, c->b + 1, T_CONTROL, t, 0, false); own(a, c->b + 2, T_CONTROL, t, 0, false); }
    own(a, c->count, T_COUNT, t, 0, true);
    for (int k = 0; k < 3; k++) if (c->ocr[k]) own(a, c->ocr[k], T_COMPARE, t, k, false);
    if (c->top) own(a, c->top, T_TOP, t, 0, false);
    if (c->kind == TIMER_16) {
        own(a, c->count + 1, T_COUNT_HIGH, t, 0, true);
        own(a, c->icr, T_CAPTURE, t, 0, true);
        own(a, c->icr + 1, T_CAPTURE_HIGH, t, 0, true);
        for (int k = 0; k < 3; k++) own(a, c->ocr[k] + 1, T_COMPARE_HIGH, t, k, false);
    }
    for (int e = 0; e < TIMER_EVENTS; e++) add_vector(a, c->vector[e], c->mask, c->bit[e], c->flags, 1 << c->bit[e], false);
}

void atmega_parts(avr_t *core);
/* The files chip*.c call this while simavr puts the chip together. */
void atmega_parts(avr_t *core)
{
    atmega_t *a = core->custom.data;
    const chip_info_t *c = a->chip;
    a->data = core->data;
    a->io = (avr_io_t){ .kind = "atmega", .reset = reset_parts };
    avr_register_io(core, &a->io);
    for (int t = 0; t < c->timers; t++) own_timer(a, t);
    for (int u = 0; u < c->usarts; u++) {
        const chip_usart_t *s = &c->usart[u];
        for (int k = UA; k <= UDR; k++) if (k != 3) own(a, (uint16_t)(s->base + k), SERIAL, u, k, k == UA || k == UB || k == UDR);
        add_vector(a, s->rx, s->base + UB, 7, s->base + UA, 0x80, true);
        add_vector(a, s->empty, s->base + UB, 5, s->base + UA, 0x20, true);
        add_vector(a, s->tx, s->base + UB, 6, s->base + UA, 0x40, false);
    }
    if (c->spi.vector) { for (uint16_t at = SPCR; at <= SPDR; at++) own(a, at, OTHER, 0, 0, at != SPCR); add_vector(a, c->spi.vector, SPCR, 7, SPSR, 0x80, false); }
    if (c->twi.vector) { for (uint16_t at = TWSR; at <= TWAMR; at++) own(a, at, OTHER, 0, 0, false); add_vector(a, c->twi.vector, TWCR, 0, TWCR, 0x80, true); }
    own(a, c->clock, OTHER, 0, 0, false);
    own(a, c->pull, OTHER, 0, 0, false);
    for (int k = 0; k < AVR_PORTS && c->port[k].name; k++) {
        uint16_t at = c->port[k].at;
        a->job[at].unit = (uint8_t)k;
        core->io[AVR_DATA_TO_IO(at)].r.c = read_pins; core->io[AVR_DATA_TO_IO(at)].r.param = a;
        for (int b = 0; b < 8; b++) if (c->port[k].pin[b] >= 0) {
            a->port[c->port[k].pin[b]] = avr_io_getirq(core, AVR_IOCTL_IOPORT_GETIRQ(c->port[k].name), b);
            for (int v = 0; v < 256; v++) if (v >> b & 1) a->spread[k][v] |= PIN(c->port[k].pin[b]);
        }
        a->exists |= a->spread[k][255];
    }
    a->volt = avr_io_getirq(core, AVR_IOCTL_ADC_GETIRQ, 0);
    a->level = avr_io_getirq(core, AVR_IOCTL_ACOMP_GETIRQ, 0);
    avr_irq_register_notify(a->volt + ADC_IRQ_OUT_TRIGGER, measure, a);
    avr_irq_register_notify(core->irq + AVR_CORE_BAD_OPCODE, unknown, a);
}

void atmega_reset(rp2040_t *p)
{
    p->stop = false; p->stop_reason[0] = 0;
    avr_reset(of(p)->core);
}

void atmega_type(rp2040_t *p, uint8_t byte)
{
    atmega_t *a = of(p);
    if (a->typed_to - a->typed_from < sizeof a->typed) a->typed[a->typed_to++ % sizeof a->typed] = byte;
    plan(p, a);
}

void atmega_analog(rp2040_t *p, int channel, double volts)
{
    if (channel < 0 || channel >= AVR_ANALOG) return;
    of(p)->volts[channel] = volts;
    if (volts >= 0) avr_raise_irq(of(p)->level + ACOMP_IRQ_ADC0 + channel, (uint32_t)(volts * 1e3 + 0.5));
}

void atmega_pin_volts(rp2040_t *p, int pin, double volts) { for (int i = 0; i < AVR_ANALOG; i++) if (of(p)->chip->analog[i] == pin) atmega_analog(p, i, volts); }

uint8_t atmega_peek(rp2040_t *p, bool flash, uint32_t at)
{
    avr_t *c = of(p)->core;
    return flash ? at <= c->flashend ? c->flash[at] : 0 : at <= c->ramend ? c->data[at] : 0;
}

uint32_t atmega_registers(rp2040_t *p, uint32_t *r)
{
    avr_t *c = of(p)->core;
    for (int i = 0; i < 32; i++) r[i] = c->data[i];
    r[32] = c->data[SPL] | (uint32_t)c->data[SPH] << 8;
    return c->pc;
}

int atmega_level(rp2040_t *p) { return of(p)->core->interrupts.running_ptr; }

double atmega_quiet_until(rp2040_t *p)
{
    atmega_t *a = of(p);
    if (!a->asleep || a->check || a->core->state != cpu_Sleeping || p->gpio_dirty) return 0;
    uint64_t next = first(a->next, simavr_next(a));
    return next == NEVER ? 1e300 : (double)(p->time_ps + (next > a->cycles ? next - a->cycles : 0) * a->ps) / 1e6;
}

void atmega_close(rp2040_t *p)
{
    atmega_t *a = of(p);
    if (!a) return;
    if (a->core) { free(a->core->data_names); avr_terminate(a->core); free(a->core); }      /* simavr forgets the names */
    free(a);
    p->avr = NULL;
}

static void quiet(avr_t *core, const int level, const char *format, va_list list) { (void)core; (void)level; (void)format; (void)list; }

/* ---------------- files --------------------------------------------------- */
static uint32_t le(const uint8_t *b, int n) { uint32_t v = 0; while (n--) v = v << 8 | b[n]; return v; }

static uint8_t *read_all(const char *path, size_t *size)
{
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    fseek(f, 0, SEEK_END);
    long n = ftell(f);
    rewind(f);
    uint8_t *b = n > 0 ? calloc(1, (size_t)n + 1) : NULL;
    *size = b ? fread(b, 1, (size_t)n, f) : 0;
    fclose(f);
    return b;
}

static bool is_elf(const uint8_t *b, size_t n) { return n > 52 && !memcmp(b, "\177ELF", 4) && le(b + 18, 2) == 83; }

bool atmega_is_firmware(const char *path)
{
    size_t n;
    uint8_t *b = read_all(path, &n);
    bool ok = b && (is_elf(b, n) || b[0] == ':');
    free(b);
    return ok;
}

static bool load_hex(atmega_t *a, const char *s)
{
    uint32_t base = 0;
    for (; (s = strchr(s, ':')); s++) {
        uint8_t b[260];
        unsigned count = 0, v, sum = 0;
        if (sscanf(s + 1, "%2x", &count) != 1) return false;
        for (unsigned i = 0; i < count + 5; i++) { if (sscanf(s + 1 + 2 * i, "%2x", &v) != 1) return false; b[i] = (uint8_t)v; sum += v; }
        if (sum & 0xff) return false;
        uint64_t at = (uint64_t)base + ((uint32_t)b[1] << 8 | b[2]);      /* 64 bits: a sum of 32 could come round to 0 */
        if (b[3] == 1) return true;
        if (b[3] == 2) base = ((uint32_t)b[4] << 8 | b[5]) << 4;
        if (b[3] == 4) base = ((uint32_t)b[4] << 8 | b[5]) << 16;
        if (b[3] == 0) { if (at + count > (uint64_t)a->core->flashend + 1) return false; memcpy(a->core->flash + at, b + 4, count); }
    }
    return false;
}

/* avr-gcc writes the name of the chip into a note, for its debugger. */
static const chip_info_t *noted(const uint8_t *b, size_t n)
{
    static const char mark[] = ".note.gnu.avr.deviceinfo";
    if (!is_elf(b, n)) return NULL;
    uint32_t table = le(b + 32, 4), size = le(b + 46, 2), count = le(b + 48, 2), names = le(b + 50, 2);
    if (table + (uint64_t)size * count > n || names >= count || size < 40) return NULL;
    uint32_t text = le(b + table + names * size + 16, 4);
    for (uint32_t i = 0; i < count; i++) {
        const uint8_t *h = b + table + i * size;
        uint32_t name = text + le(h, 4), at = le(h + 16, 4), length = le(h + 20, 4);
        if (name + sizeof mark > n || memcmp(b + name, mark, sizeof mark) || at + (uint64_t)length > n) continue;
        for (uint32_t k = at; k + 10 < at + length; k++) if (!memcmp(b + k, "at", 2) && memchr(b + k, 0, at + length - k)) { const chip_info_t *c = chip_info((const char *)b + k); if (c) return c; }
    }
    return NULL;
}

/* LPM, ELPM and SPM take any address of 24 bits, and simavr does not compare it with the size of the flash. So that a program cannot
   read or change the memory of this one, there is room for all of them. The system only gives what is used. */
#define FLASH_REACH ((1u << 24) + 512)
static bool widen_flash(avr_t *c)
{
    uint8_t *wide = calloc(1, FLASH_REACH);
    if (!wide) return false;
    memcpy(wide, c->flash, c->flashend + 3);                       /* and simavr's mark behind the end */
    free(c->flash);
    c->flash = wide;
    return true;
}

bool atmega_open(rp2040_t *p, const char *path, const char *chip)
{
    size_t n;
    uint8_t *b = read_all(path, &n);
    atmega_t *a = b ? calloc(1, sizeof *a) : NULL;
    bool ok = a;
    p->avr = a;
    if (ok) {
        a->pins = p;
        a->chip = chip_info(chip ? chip : "");
        if (!a->chip) a->chip = noted(b, n);
        if (!a->chip) a->chip = chip_info("atmega328p");
        a->ps = a->chip->ps;
        for (int i = 0; i < AVR_ANALOG; i++) a->volts[i] = -1;
        avr_global_logger_set(quiet);
        avr_t *c = a->core = avr_make_mcu_by_name(a->chip->name);
        c->frequency = core_hz(a);
        c->vcc = c->avcc = c->aref = VCC;
        c->options.no_pullups = 1;                              /* the pull-ups are in gpio.c, together with what is connected */
        c->custom.data = a;
        avr_init(c);
        ok = widen_flash(c);
        if (!ok) { }
        else if (b[0] == ':') ok = load_hex(a, (const char *)b);
        else for (uint64_t i = 0, at = le(b + 28, 4); i < le(b + 44, 2) && ok; i++, at += le(b + 42, 2)) {
            if (at + 32 > n) { ok = false; break; }
            /* 64 bits: a sum of 32 could come round to 0. */
            uint64_t from = le(b + at + 4, 4), to = le(b + at + 12, 4), size = le(b + at + 16, 4), rom = 0x810000 + c->e2end + 1;
            if (le(b + at, 4) != 1 || !size) continue;
            if (to >= 0x810000 && to < rom && from + size <= n) {
                avr_eeprom_desc_t desc = { .ee = b + from, .offset = (uint16_t)(to - 0x810000), .size = (uint32_t)(size > rom - to ? rom - to : size) };
                avr_ioctl(c, AVR_IOCTL_EEPROM_SET, &desc);
                continue;
            }
            ok = to + size <= (uint64_t)c->flashend + 1 && from + size <= n;
            if (ok) memcpy(c->flash + to, b + from, size);
        }
    }
    free(b);
    if (ok) atmega_reset(p); else atmega_close(p);
    return ok;
}
