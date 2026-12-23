/*
 * can.c - MCP2515 (CAN controller on SPI) and MCP2551 (its driver for the two wires).
 *
 * The controller works bit by bit on its pins RXCAN and TXCAN, with arbitration, stuff bits, CRC, acknowledge and error
 * frames, so any number of them can share a bus. Register names are those of the datasheet.
 */
#include "../include/icsim.h"
#include <string.h>

/* === CONTROL KNOBS === */
#define FRAME_BITS 140                        /* of the longest frame without stuff bits: 1 + 38 + 64 + 15 */

enum { TXCAN, RXCAN, INT_PIN = 11, SCK, SI, SO, CS, RESET };
enum { BFPCTRL = 0x0c, TXRTSCTRL, CANSTAT, CANCTRL, TEC = 0x1c, REC, CNF3 = 0x28, CNF2, CNF1, CANINTE, CANINTF, EFLG, TXB0 = 0x30, RXB0 = 0x60, RXB1 = 0x70 };
enum { NORMAL, SLEEP, LOOPBACK, LISTEN, CONFIG };
enum { TXREQ = 8, TXERR = 16, MLOA = 32, ABTF = 64, RX0IF = 1, RX1IF = 2, ERRIF = 32, MERRF = 128 };
enum { WAIT, IDLE, FRAME, TAIL, PAUSE, ERROR_FLAG, ERROR_END };          /* of the bus, as this chip sees it */

typedef struct {
    uint8_t reg[128];
    /* SPI */
    int     bits, in, mask, out, index, command, address;
    /* bus */
    int     phase, n, same, last, tail, quiet;      /* n: bits of the frame without stuff bits */
    uint8_t rx[FRAME_BITS + 8], tx[FRAME_BITS + 8];
    int     length, sending, sent;                  /* sending: number of the transmit buffer, -1 = none; sent: level now on TXCAN */
    bool    good, stuff, waits, resting;                   /* resting: the bus is quiet and nothing waits, so no bits are counted */
} can_t;

static int mode(can_t *c) { return c->reg[CANCTRL] >> 5; }
static void can_signal(ic_t *ic)
{
    IC_STATE(can_t, c);
    static const uint8_t CODE[] = { 32, 1, 64, 2, 4, 3, 8, 4, 16, 5, 1, 6, 2, 7 };      /* flag, ICOD: the first one counts */
    int on = c->reg[CANINTE] & c->reg[CANINTF], code = 0;
    for (int i = 0; i < 14 && !code; i += 2) if (on & CODE[i]) code = CODE[i + 1];
    c->reg[CANSTAT] = (uint8_t)(mode(c) << 5 | code << 1);
    ic_drive(ic, INT_PIN, !on, IC_NS(50));
    for (int k = 0; k < 2; k++) {              /* RX0BF is pin 10, RX1BF pin 9 */
        int b = c->reg[BFPCTRL] >> k;
        if (!(b & 4)) ic_release(ic, 10 - k, 0); else ic_drive(ic, 10 - k, b & 1 ? !(c->reg[CANINTF] >> k & 1) : b >> 4 & 1, IC_NS(50));
    }
}
static void can_level(ic_t *ic, int level)
{
    IC_STATE(can_t, c);
    if (level != c->sent) ic_drive(ic, TXCAN, mode(c) == LOOPBACK ? 1 : level, IC_NS(10));
    c->sent = level;
}

/* ---------------- time of a bit */
static ic_time quantum(ic_t *ic) { IC_STATE(can_t, c); double hz = ic_param(ic, "crystal"); return (ic_time)(2e12 * ((c->reg[CNF1] & 63) + 1) / (hz > 1 ? hz : 1)); }
static int before_sample(can_t *c) { return 1 + (c->reg[CNF2] & 7) + 1 + (c->reg[CNF2] >> 3 & 7) + 1; }
static int after_sample(can_t *c)
{
    int one = (c->reg[CNF2] >> 3 & 7) + 1;
    return c->reg[CNF2] & 0x80 ? (c->reg[CNF3] & 7) + 1 : one > 2 ? one : 2;
}
static void bit_begins(ic_t *ic, ic_time late)
{
    IC_STATE(can_t, c);
    ic_time q = quantum(ic);
    c->resting = false;
    ic_timer(ic, 1, before_sample(c) * q - late);
    ic_timer(ic, 0, (before_sample(c) + after_sample(c)) * q - late);
}

/* ---------------- frames */
static void push(uint8_t *to, int *n, unsigned value, int bits) { while (bits--) to[(*n)++] = value >> bits & 1; }
static unsigned pull(const uint8_t *from, int at, int bits) { unsigned v = 0; while (bits--) v = v << 1 | from[at++]; return v; }
static unsigned crc15(const uint8_t *bit, int n)
{
    unsigned crc = 0;
    for (int i = 0; i < n; i++) { bool flip = bit[i] ^ (crc >> 14 & 1); crc = crc << 1 & 0x7fff; if (flip) crc ^= 0x4599; }
    return crc;
}
/* With the CRC. 0: not known yet. */
static int frame_length(const uint8_t *b, int n)
{
    if (n < 14) return 0;
    int head = b[13] ? 39 : 19;
    if (n < head) return 0;
    int bytes = (int)pull(b, head - 4, 4);
    bool remote = b[13] ? b[32] : b[12];
    return head + (remote ? 0 : 8 * (bytes > 8 ? 8 : bytes)) + 15;
}
static void frame_make(can_t *c, int buffer)
{
    uint8_t *r = &c->reg[TXB0 + 16 * buffer];
    int n = 0, bytes = r[5] & 15;
    unsigned id = (unsigned)r[1] << 3 | r[2] >> 5, more = (r[2] & 3u) << 16 | (unsigned)r[3] << 8 | r[4], remote = r[5] >> 6 & 1;
    push(c->tx, &n, 0, 1); push(c->tx, &n, id, 11);
    if (r[2] & 8) { push(c->tx, &n, 3, 2); push(c->tx, &n, more, 18); push(c->tx, &n, remote, 1); push(c->tx, &n, 0, 2); }
    else { push(c->tx, &n, remote, 1); push(c->tx, &n, 0, 2); }
    push(c->tx, &n, (unsigned)bytes, 4);
    for (int i = 0; i < bytes && i < 8 && !remote; i++) push(c->tx, &n, r[6 + i], 8);
    push(c->tx, &n, crc15(c->tx, n), 15);
    c->length = n;
}
/* The waiting buffer with the highest priority. */
static int next_buffer(can_t *c)
{
    int best = -1;
    if (mode(c) != NORMAL && mode(c) != LOOPBACK) return -1;
    for (int k = 0; k < 3; k++) if (c->reg[TXB0 + 16 * k] & TXREQ && (best < 0 || (c->reg[TXB0 + 16 * k] & 3) >= (c->reg[TXB0 + 16 * best] & 3))) best = k;
    return best;
}

/* ---------------- receiving */
static bool passes(can_t *c, const uint8_t *id, bool extended, const uint8_t *data, int mask, int filter)
{
    const uint8_t *m = &c->reg[mask], *f = &c->reg[filter];
    if ((f[1] >> 3 & 1) != extended) return false;
    if ((id[0] ^ f[0]) & m[0] || (id[1] ^ f[1]) & m[1] & 0xe0) return false;
    if (extended) return !((id[1] ^ f[1]) & m[1] & 3) && !((id[2] ^ f[2]) & m[2]) && !((id[3] ^ f[3]) & m[3]);
    return !((data[0] ^ f[2]) & m[2]) && !((data[1] ^ f[3]) & m[3]);         /* of standard frames the first two bytes count */
}
static void frame_keep(ic_t *ic)
{
    IC_STATE(can_t, c);
    static const uint8_t FILTER[] = { 0x00, 0x04, 0x08, 0x10, 0x14, 0x18 };
    const uint8_t *b = c->rx;
    bool extended = b[13], remote = extended ? b[32] : b[12];
    unsigned id = pull(b, 1, 11), more = extended ? pull(b, 14, 18) : 0;
    int head = extended ? 39 : 19, bytes = (int)pull(b, head - 4, 4);
    uint8_t name[4] = { (uint8_t)(id >> 3), (uint8_t)(id << 5 | (unsigned)extended << 3 | (!extended && remote) << 4 | more >> 16), (uint8_t)(more >> 8), (uint8_t)more }, data[8] = { 0 };
    for (int i = 0; i < 8 && i < bytes && !remote; i++) data[i] = (uint8_t)pull(b, head + 8 * i, 8);
    int into = -1, hit = 0;
    if ((c->reg[RXB0] & 0x60) == 0x60) into = 0;
    for (int f = 0; f < 2 && into < 0; f++) if (passes(c, name, extended, data, 0x20, FILTER[f])) { into = 0; hit = f; }
    if (into == 0 && c->reg[CANINTF] & RX0IF) {
        if (c->reg[RXB0] & 4) into = 1;                                              /* rolls over */
        else { c->reg[EFLG] |= 64; c->reg[CANINTF] |= ERRIF; return; }
    }
    if (into < 0 && (c->reg[RXB1] & 0x60) == 0x60) into = 1;
    for (int f = 2; f < 6 && into < 0; f++) if (passes(c, name, extended, data, 0x24, FILTER[f])) { into = 1; hit = f; }
    if (into < 0) return;
    if (into == 1 && c->reg[CANINTF] & RX1IF) { c->reg[EFLG] |= 128; c->reg[CANINTF] |= ERRIF; return; }
    uint8_t *r = &c->reg[into ? RXB1 : RXB0];
    r[0] = into ? (uint8_t)((r[0] & 0x60) | remote << 3 | hit) : (uint8_t)((r[0] & 0x64) | remote << 3 | (r[0] >> 1 & 2) | (hit & 1));
    memcpy(r + 1, name, 4);
    r[5] = (uint8_t)(bytes | (extended && remote) << 6);
    memcpy(r + 6, data, 8);
    c->reg[CANINTF] |= into ? RX1IF : RX0IF;
}

static void count_errors(can_t *c, int tx, int rx)
{
    int t = c->reg[TEC] + tx, r = c->reg[REC] + rx;
    bool off = t > 255;
    c->reg[TEC] = (uint8_t)(off ? 255 : t < 0 ? 0 : t);
    c->reg[REC] = (uint8_t)(r > 255 ? 255 : r < 0 ? 0 : r);
    t = c->reg[TEC]; r = c->reg[REC];
    int was = c->reg[EFLG], now = (was & 0xc0) | (off || (was & 32)) << 5 | (t > 127) << 4 | (r > 127) << 3 | (t > 95) << 2 | (r > 95) << 1 | (t > 95 || r > 95);
    c->reg[EFLG] = (uint8_t)now;
    if (now & ~was) c->reg[CANINTF] |= ERRIF;
}
static void bus_error(ic_t *ic, bool unanswered)
{
    IC_STATE(can_t, c);
    c->reg[CANINTF] |= MERRF;
    if (c->sending >= 0) {
        uint8_t *r = &c->reg[TXB0 + 16 * c->sending];
        r[0] |= TXERR;
        if (c->reg[CANCTRL] & 8) r[0] = (uint8_t)((r[0] & ~TXREQ) | ABTF);          /* one shot */
        if (!unanswered || c->reg[TEC] < 128) count_errors(c, 8, 0);
    } else if (mode(c) != LISTEN) count_errors(c, 0, 1);
    c->waits = c->sending >= 0 && c->reg[EFLG] & 16;
    c->sending = -1;
    c->phase = c->reg[EFLG] & 32 ? WAIT : ERROR_FLAG;
    c->tail = c->quiet = 0;
}

/* The middle of a bit: what is on the bus? */
static void bit_sample(ic_t *ic)
{
    IC_STATE(can_t, c);
    int level = mode(c) == LOOPBACK ? c->sent : ic_read(ic, RXCAN);
    c->quiet = level ? c->quiet + 1 : 0;
    switch (c->phase) {
    case WAIT: if (c->quiet >= (c->reg[EFLG] & 32 ? 128 * 11 : 11)) { c->phase = IDLE; if (c->reg[EFLG] & 32) { c->reg[EFLG] = c->reg[TEC] = c->reg[REC] = 0; } } return;
    case IDLE:
        if (level) return;
        c->phase = FRAME; c->n = 1; c->rx[0] = 0; c->same = 1; c->last = 0; c->stuff = false;
        return;
    case FRAME:
        if (c->sending >= 0 && level != c->sent) {
            bool choosing = c->n < (c->tx[13] ? 33 : 13) && !c->stuff;
            if (!level && choosing) { c->reg[TXB0 + 16 * c->sending] |= MLOA; c->sending = -1; }      /* another one is more important */
            else { bus_error(ic, false); return; }
        }
        if (c->stuff) {
            if (level == c->last) { bus_error(ic, false); return; }
            c->stuff = false; c->same = 1; c->last = level;
        } else {
            c->rx[c->n++] = (uint8_t)level;
            c->same = level == c->last ? c->same + 1 : 1;
            c->last = level;
            c->stuff = c->same == 5;
        }
        int length = frame_length(c->rx, c->n);
        if (!length || c->n < length || c->stuff) return;
        c->good = crc15(c->rx, length - 15) == pull(c->rx, length - 15, 15);
        c->phase = TAIL; c->tail = 0;
        return;
    case TAIL:                                /* 0 delimiter, 1 acknowledge, 2 delimiter, 3 to 9 end */
        if (c->tail == 1) {
            if (c->sending >= 0 && level && mode(c) != LOOPBACK) { bus_error(ic, true); return; }
        } else if (!level && c->tail < 9) { bus_error(ic, false); return; }
        if (c->tail == 2 && !c->good) { bus_error(ic, false); return; }
        if (++c->tail < 10) return;
        if (c->sending >= 0) {
            c->reg[TXB0 + 16 * c->sending] &= (uint8_t)~(TXREQ | TXERR | MLOA | ABTF);
            c->reg[CANINTF] |= (uint8_t)(4 << c->sending);
            count_errors(c, -1, 0);
        } else count_errors(c, 0, -1);
        if (c->sending < 0 || mode(c) == LOOPBACK) frame_keep(ic);
        c->sending = -1;
        c->phase = PAUSE; c->tail = 0;
        return;
    case PAUSE: if (!level) { c->phase = IDLE; bit_sample(ic); return; } if (++c->tail == 3) c->phase = IDLE; return;
    case ERROR_FLAG: if (++c->tail == 6) { c->phase = ERROR_END; c->quiet = 0; } return;
    case ERROR_END: if (c->quiet >= 8) { c->phase = PAUSE; c->tail = c->waits ? -8 : 0; } return;      /* error passive senders wait longer */
    }
}

/* The start of a bit: what does this chip put on the bus? */
static void bit_drive(ic_t *ic)
{
    IC_STATE(can_t, c);
    int level = 1;
    if (c->phase == IDLE && (c->sending = next_buffer(c)) >= 0) {
        c->reg[TXB0 + 16 * c->sending] &= (uint8_t)~(TXERR | MLOA | ABTF);
        frame_make(c, c->sending);
        level = 0;
    }
    else if (c->phase == FRAME && c->sending >= 0) level = c->stuff ? !c->last : c->tx[c->n];
    else if (c->phase == TAIL && c->tail == 1) level = !(c->sending < 0 && c->good && mode(c) == NORMAL);
    else if (c->phase == ERROR_FLAG) level = mode(c) == LISTEN || c->reg[EFLG] & 0x18;
    can_level(ic, level);
}

static void can_timer(ic_t *ic, int id)
{
    IC_STATE(can_t, c);
    if (mode(c) == CONFIG || mode(c) == SLEEP) return;
    if (id) { bit_sample(ic); can_signal(ic); return; }
    if (c->phase == IDLE && next_buffer(c) < 0) { c->resting = true; return; }
    bit_begins(ic, 0);
    bit_drive(ic);
}

static void can_wake(ic_t *ic) { IC_STATE(can_t, c); if (c->resting && next_buffer(c) >= 0) can_timer(ic, 0); }

/* A chip that listens starts its bits with the edges of the others. */
static void can_bus_edge(ic_t *ic, int level)
{
    IC_STATE(can_t, c);
    if (level || mode(c) == CONFIG || mode(c) == SLEEP || mode(c) == LOOPBACK || c->sending >= 0 || !c->sent) return;
    bit_begins(ic, 0);
}

/* ---------------- registers and SPI */
static void can_mode(ic_t *ic, int was)
{
    IC_STATE(can_t, c);
    int now = mode(c);
    if (now == was) return;
    c->sending = -1; c->quiet = 0; c->phase = WAIT;
    can_level(ic, 1);
    if (now == CONFIG || now == SLEEP) { ic_timer(ic, 0, -1); ic_timer(ic, 1, -1); }
    else if (now <= LISTEN) bit_begins(ic, 0);
}
static void can_power(ic_t *ic)
{
    IC_STATE(can_t, c);
    memset(c, 0, sizeof *c);
    c->reg[CANCTRL] = 0x87;
    c->sending = -1; c->sent = 1;
    ic_timer(ic, 0, -1); ic_timer(ic, 1, -1);
    ic_drive(ic, TXCAN, 1, 0);
    ic_release(ic, SO, 0);
    can_signal(ic);
}
static void reg_write(ic_t *ic, int at, uint8_t v, uint8_t mask)
{
    IC_STATE(can_t, c);
    int was = mode(c);
    at &= 127;
    if ((at & 15) == CANCTRL || (at & 15) == CANSTAT) at &= 15;                       /* the same ones in every row */
    bool settings = at < 0x0c || (at >= 0x10 && at < 0x1c) || (at >= 0x20 && at < 0x2b);
    if (at == CANSTAT || at == TEC || at == REC || (settings && was != CONFIG)) return;
    if (at == EFLG) mask &= 0xc0;
    if (at == RXB0) mask &= 0x64;
    if (at == RXB1) mask &= 0x60;
    if (at >= TXB0 && at < RXB0 && !(at & 15)) mask &= 11;
    c->reg[at] = (uint8_t)((c->reg[at] & ~mask) | (v & mask));
    if (at == CANCTRL) can_mode(ic, was);
    can_wake(ic);
    can_signal(ic);
}
static uint8_t reg_read(can_t *c, int at) { at &= 127; return c->reg[(at & 15) == CANCTRL || (at & 15) == CANSTAT ? at & 15 : at]; }
static uint8_t quick_status(can_t *c)
{
    int s = c->reg[CANINTF] & 3;
    for (int k = 0; k < 3; k++) s |= (c->reg[TXB0 + 16 * k] >> 3 & 1) << (2 + 2 * k) | (c->reg[CANINTF] >> (2 + k) & 1) << (3 + 2 * k);
    return (uint8_t)s;
}
static uint8_t rx_status(can_t *c)
{
    int full = c->reg[CANINTF] & 3, at = full & 1 ? RXB0 : RXB1;
    bool extended = c->reg[at + 2] & 8, remote = c->reg[at] & 8;
    return (uint8_t)(full << 6 | (full ? extended << 4 | remote << 3 | (c->reg[at] & (at == RXB0 ? 1 : 7)) : 0));
}
/* Returns what the chip sends next, -1 for nothing. */
static int spi_byte(ic_t *ic, uint8_t b)
{
    IC_STATE(can_t, c);
    static const uint8_t LOAD[] = { 0x31, 0x36, 0x41, 0x46, 0x51, 0x56 }, READ[] = { 0x61, 0x66, 0x71, 0x76 };
    int i = c->index++;
    if (!i) {
        c->command = b;
        if (b == 0xc0) { can_power(ic); c->index = 1; }
        else if ((b & 0xf8) == 0x80) { for (int k = 0; k < 3; k++) if (b >> k & 1) c->reg[TXB0 + 16 * k] |= TXREQ; can_wake(ic); }
        else if ((b & 0xf8) == 0x40 && (b & 7) < 6) c->address = LOAD[b & 7];
        else if ((b & 0xf9) == 0x90) { c->address = READ[b >> 1 & 3]; return reg_read(c, c->address++); }
        else if (b == 0xa0) return quick_status(c);
        else if (b == 0xb0) return rx_status(c);
        return -1;
    }
    if (c->command == 0x03) { if (i == 1) c->address = b; return reg_read(c, c->address++); }
    if ((c->command & 0xf9) == 0x90) return reg_read(c, c->address++);
    if (c->command == 0xa0) return quick_status(c);
    if (c->command == 0xb0) return rx_status(c);
    if (c->command == 0x02) { if (i == 1) c->address = b; else reg_write(ic, c->address++, b, 0xff); }
    else if ((c->command & 0xf8) == 0x40) reg_write(ic, c->address++, b, 0xff);
    else if (c->command == 0x05) { if (i == 1) c->address = b; else if (i == 2) c->mask = b; else if (i == 3) reg_write(ic, c->address, b, (uint8_t)c->mask); }
    return -1;
}
static void can_edge(ic_t *ic, int pin, int level)
{
    IC_STATE(can_t, c);
    if (pin == RXCAN) { can_bus_edge(ic, level); return; }
    if (pin == RESET) { if (!level) can_power(ic); return; }
    if (pin >= 3 && pin <= 5 && !level && c->reg[TXRTSCTRL] >> (pin - 3) & 1) { c->reg[TXB0 + 16 * (pin - 3)] |= TXREQ; can_wake(ic); return; }
    if (pin == CS) {
        if (level && c->index && (c->command & 0xf9) == 0x90) { c->reg[CANINTF] &= (uint8_t)~(c->command & 4 ? RX1IF : RX0IF); can_signal(ic); }
        c->bits = c->index = c->in = 0; c->out = -1; c->command = 0;
        ic_release(ic, SO, IC_NS(50));
        return;
    }
    if (pin != SCK || ic_read(ic, CS)) return;
    if (level) {
        c->in = (c->in << 1 | ic_read(ic, SI)) & 0xff;
        if (++c->bits % 8 == 0) c->out = spi_byte(ic, (uint8_t)c->in);
    } else if (c->out >= 0) ic_drive(ic, SO, c->out >> (7 - (c->bits & 7)) & 1, IC_NS(30));
}
static const ic_model_t mcp2515 = { .name = "MCP2515", .title = "CAN controller, SPI", .group = "CAN",
    .pins = "TXCAN> RXCAN CLKOUT. /TX0RTS /TX1RTS /TX2RTS OSC2. OSC1. VSS- /RX1BF> /RX0BF> /INT> SCK SI SO> /CS /RESET VDD+",
    .params = "crystal=16M:Hz", .state_size = sizeof(can_t), .start = can_power, .on_edge = can_edge, .on_timer = can_timer };

/* ---------------- MCP2551: two wires --------------------------------------------------- */
enum { TXD, VSS, VDD, RXD, VREF, CANL, CANH, RS };
static void wires(ic_t *ic, int recessive)
{
    if (recessive) { ic_drive_from(ic, CANH, VDD, -2.5, 25000, IC_NS(60)); ic_drive_from(ic, CANL, VDD, -2.5, 25000, IC_NS(60)); }
    else { ic_drive_from(ic, CANH, VDD, -1.5, 15, IC_NS(60)); ic_drive_from(ic, CANL, VSS, 1.5, 15, IC_NS(60)); }
}
static void wires_build(ic_t *ic) { ic_watch(ic, 0, CANH, CANL, 1, 0.7, 0.2); }
static void wires_start(ic_t *ic)
{
    ic_drive(ic, RXD, 1, 0);
    wires(ic, ic_read(ic, TXD));
}
static void wires_edge(ic_t *ic, int pin, int level) { if (pin == TXD) wires(ic, level); }
static void wires_seen(ic_t *ic, int id, int above) { (void)id; ic_drive(ic, RXD, !above, IC_NS(60)); }
static const ic_model_t mcp2551 = { .name = "MCP2551", .title = "CAN driver for CANH and CANL", .group = "CAN", .pins = "TXD VSS- VDD+ RXD> VREF. CANL= CANH= RS=",
    .build = wires_build, .start = wires_start, .on_edge = wires_edge, .on_threshold = wires_seen, .input = IC_TTL };

const ic_model_t *const can_models[] = { &mcp2515, &mcp2551, NULL };
