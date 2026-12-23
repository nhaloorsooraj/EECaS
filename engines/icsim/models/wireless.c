/*
 * wireless.c - HC-05 (Bluetooth with a serial port) and RC522 (reader for RFID cards, with an MFRC522 on it).
 *
 * The radio itself is not simulated: what one side sends, the other side gets. What the HC-05 sends goes to icsim_talk(), and what it gets comes
 * from icsim_hear(): the program joins it to the phone in its window, or to modules on other boards. The reader sees one card of the type MIFARE Classic 1K, with its memory, keys and answers.
 */
#include "../include/icsim.h"
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* === CONTROL KNOBS === */
#define LINE_BYTES 4096                       /* that wait in a module, in each direction */
#define LOOK_MS 2                             /* how often a module looks if it still has somebody to talk to */
#define ANSWER_MS 2                           /* until a module says something */

/* ---------------- a queue of bytes ---------------- */
typedef struct { uint8_t byte[LINE_BYTES]; int from, n; } queue_t;
static void put_byte(queue_t *q, uint8_t b) { if (q->n < LINE_BYTES) q->byte[(q->from + q->n++) % LINE_BYTES] = b; }
static uint8_t take_byte(queue_t *q) { uint8_t b = q->byte[q->from]; q->from = (q->from + 1) % LINE_BYTES; q->n--; return b; }

/* ---------------- HC-05 --------------------------------------------------- */
enum { EN, HC_VCC, HC_GND, TXD, RXD, STATE };
enum { RX_BIT, TX_BIT, LOOK };          /* timers */
typedef struct {
    int      baud, stops, now;            /* now: the speed in use */
    char     name[32], pin[16], line[64];
    int      length, role;
    bool     setup, joined;                   /* setup: waits for AT commands */
    int      rx, rx_bits, tx, tx_bits;
    queue_t  out, air;                        /* to the TXD pin, and to the other side */
} hc05_t;

static ic_time hc_bit(hc05_t *h) { return (ic_time)(1e12 / h->now); }
static void hc_send(ic_t *ic, const char *text, int n)
{
    IC_STATE(hc05_t, h);
    bool rests = !h->out.n && !h->tx_bits;
    for (int i = 0; i < n; i++) put_byte(&h->out, (uint8_t)text[i]);
    if (rests && h->out.n) ic_timer(ic, TX_BIT, IC_MS(ANSWER_MS));
}
static void hc_say(ic_t *ic, const char *text) { hc_send(ic, text, (int)strlen(text)); hc_send(ic, "\r\n", 2); }

static void hc_join(ic_t *ic)
{
    IC_STATE(hc05_t, h);
    h->joined = !h->setup && strcmp(ic_text(ic, "talks_to"), "nobody");
    ic_drive(ic, STATE, h->joined, IC_US(1));
}
static void hc_power(ic_t *ic)
{
    IC_STATE(hc05_t, h);
    if (!h->baud) {                           /* the settings stay without power */
        double baud = ic_param(ic, "baud");
        h->baud = baud >= 1200 && baud <= 1382400 ? (int)baud : 9600;
        snprintf(h->name, sizeof h->name, "HC-05");
        snprintf(h->pin, sizeof h->pin, "1234");
    }
    h->setup = ic_read(ic, EN);
    h->now = h->setup ? 38400 : h->baud;      /* with EN high at the start it is always this one */
    h->length = h->rx_bits = h->tx_bits = 0;
    h->out.n = h->air.n = 0;
    ic_drive(ic, TXD, 1, 0);
    ic_timer(ic, RX_BIT, -1); ic_timer(ic, TX_BIT, -1);
    ic_timer(ic, LOOK, IC_MS(LOOK_MS));
    hc_join(ic);
}

static void hc_command(ic_t *ic)
{
    IC_STATE(hc05_t, h);
    char *s = h->line, answer[96];
    if (toupper((unsigned char)s[0]) != 'A' || toupper((unsigned char)s[1]) != 'T') { hc_say(ic, "ERROR:(0)"); return; }
    if (!s[2]) { hc_say(ic, "OK"); return; }
    if (s[2] != '+') { hc_say(ic, "ERROR:(0)"); return; }
    s += 3;
    char *value = strpbrk(s, "=?");
    bool asks = value && *value == '?';
    if (value) *value++ = 0;
    for (char *k = s; *k; k++) *k = (char)toupper((unsigned char)*k);
    answer[0] = 0;
    if (!strcmp(s, "RESET")) { hc_say(ic, "OK"); h->setup = false; h->now = h->baud; }
    else if (!strcmp(s, "ORGL")) { h->baud = 0; bool setup = h->setup; int now = h->now; hc_power(ic); h->setup = setup; h->now = now; hc_say(ic, "OK"); }
    else if (!strcmp(s, "VERSION")) { hc_say(ic, "+VERSION:2.0-20100601"); hc_say(ic, "OK"); }
    else if (!strcmp(s, "ADDR")) { hc_say(ic, "+ADDR:98D3:31:F50001"); hc_say(ic, "OK"); }
    else if (!strcmp(s, "STATE")) { hc_say(ic, h->joined ? "+STATE:CONNECTED" : "+STATE:INITIALIZED"); hc_say(ic, "OK"); }
    else if (!strcmp(s, "NAME") || !strcmp(s, "PSWD")) {
        char *to = *s == 'N' ? h->name : h->pin;
        size_t room = *s == 'N' ? sizeof h->name : sizeof h->pin;
        if (asks) { snprintf(answer, sizeof answer, "+%s:%s", s, to); hc_say(ic, answer); }
        else if (value && *value) snprintf(to, room, "%s", value);
        else { hc_say(ic, "ERROR:(0)"); return; }
        hc_say(ic, "OK");
    } else if (!strcmp(s, "ROLE")) {
        if (asks) { snprintf(answer, sizeof answer, "+ROLE:%d", h->role); hc_say(ic, answer); }
        else if (value && *value >= '0' && *value <= '2') h->role = *value - '0';
        else { hc_say(ic, "ERROR:(0)"); return; }
        hc_say(ic, "OK");
    } else if (!strcmp(s, "UART")) {
        int baud = 0, stop = 0, parity = 0;
        if (asks) { snprintf(answer, sizeof answer, "+UART:%d,0,0", h->baud); hc_say(ic, answer); }
        else if (value && sscanf(value, "%d,%d,%d", &baud, &stop, &parity) >= 1 && baud >= 1200 && baud <= 1382400) h->baud = baud;       /* from the next start on */
        else { hc_say(ic, "ERROR:(0)"); return; }
        hc_say(ic, "OK");
    } else if (!strcmp(s, "CMODE") || !strcmp(s, "BIND") || !strcmp(s, "INIT") || !strcmp(s, "PAIR") || !strcmp(s, "LINK") || !strcmp(s, "INQM") || !strcmp(s, "CLASS") || !strcmp(s, "RMAAD")) hc_say(ic, "OK");
    else hc_say(ic, "ERROR:(0)");
}

static void hc_received(ic_t *ic, uint8_t b)
{
    IC_STATE(hc05_t, h);
    if (h->setup) {
        if (b == '\n' || b == '\r') { h->line[h->length] = 0; if (h->length) hc_command(ic); h->length = 0; }
        else if (h->length < (int)sizeof h->line - 1) h->line[h->length++] = (char)b;
        return;
    }
    if (h->joined) put_byte(&h->air, b);
}

static void hc_edge(ic_t *ic, int pin, int level)
{
    IC_STATE(hc05_t, h);
    if (pin == EN) { h->setup = level; if (!level) h->now = h->baud; h->length = 0; hc_join(ic); }
    if (pin == RXD && !level && !h->rx_bits) { h->rx_bits = 9; h->rx = 0; ic_timer(ic, RX_BIT, hc_bit(h) * 3 / 2); }
}

static void hc_timer(ic_t *ic, int id)
{
    IC_STATE(hc05_t, h);
    if (id == RX_BIT) {
        int level = ic_read(ic, RXD);
        if (--h->rx_bits) { h->rx = h->rx >> 1 | level << 7; ic_timer(ic, RX_BIT, hc_bit(h)); }
        else if (level) hc_received(ic, (uint8_t)h->rx);          /* without a stop bit it was no byte at this speed */
    } else if (id == TX_BIT) {
        if (!h->tx_bits) {
            if (!h->out.n) return;
            h->tx = take_byte(&h->out) | 0x100;
            h->tx_bits = 10;
            ic_drive(ic, TXD, 0, 0);
        } else { ic_drive(ic, TXD, h->tx & 1, 0); h->tx >>= 1; }
        h->tx_bits--;
        ic_timer(ic, TX_BIT, hc_bit(h));
    } else {
        hc_join(ic);
        ic_timer(ic, LOOK, IC_MS(LOOK_MS));
    }
}
static void hc_hear(ic_t *ic, const char *bytes, int n) { IC_STATE(hc05_t, h); if (h->joined) hc_send(ic, bytes, n); }
static int hc_talk(ic_t *ic, char *out, int max) { IC_STATE(hc05_t, h); int n = 0; while (h->air.n && n < max) out[n++] = (char)take_byte(&h->air); return n; }
static const ic_model_t hc05 = { .name = "HC-05", .title = "Bluetooth module with a serial port", .group = "Wireless", .pins = "EN VCC+ GND- TXD> RXD STATE>",
    .params = "talks_to=phone:phone|module_A|module_B|module_C|nobody baud=9600:baud", .state_size = sizeof(hc05_t), .start = hc_power, .on_edge = hc_edge, .on_timer = hc_timer,
    .hear = hc_hear, .talk = hc_talk, .input = IC_TTL };

/* ---------------- the card: MIFARE Classic 1K --------------------------------- */
enum { SLEEPS, READY, ACTIVE, HALTED };
typedef struct {
    uint8_t uid[4], block[64][16], value[4];
    int     state, sector, writes, counts;    /* sector: the one that a key was right for, -1 none; writes: block that data comes for, counts: the same for C0, C1, C2 */
    bool    was_halted;
    int     count_block;
} card_t;

static unsigned crc_a(const uint8_t *b, int n, unsigned crc)
{
    while (n--) {
        uint8_t v = *b++ ^ (uint8_t)crc;
        v ^= (uint8_t)(v << 4);
        crc = (crc >> 8) ^ (unsigned)v << 8 ^ (unsigned)v << 3 ^ v >> 4;
    }
    return crc & 0xffff;
}
static bool crc_right(const uint8_t *b, int n) { return n > 2 && crc_a(b, n - 2, 0x6363) == (unsigned)(b[n - 2] | b[n - 1] << 8); }
static int with_crc(uint8_t *b, int n) { unsigned c = crc_a(b, n, 0x6363); b[n] = (uint8_t)c; b[n + 1] = (uint8_t)(c >> 8); return n + 2; }

static void card_new(card_t *c, const uint8_t *uid)
{
    static const uint8_t TRAILER[16] = { 255, 255, 255, 255, 255, 255, 0xff, 0x07, 0x80, 0x69, 255, 255, 255, 255, 255, 255 };
    memset(c, 0, sizeof *c);
    memcpy(c->uid, uid, 4);
    memcpy(c->block[0], uid, 4);
    c->block[0][4] = uid[0] ^ uid[1] ^ uid[2] ^ uid[3];
    c->block[0][5] = 8; c->block[0][6] = 4;
    for (int i = 3; i < 64; i += 4) for (int k = 0; k < 16; k++) c->block[i][k] = TRAILER[k];
    c->sector = c->writes = c->counts = -1;
}
static void card_off(card_t *c) { c->state = SLEEPS; c->sector = c->writes = c->counts = -1; }

/* What the card answers. Gives the number of bytes, 0 for none. *bits: of the last byte, 0 for all. */
static int card_answer(card_t *c, const uint8_t *in, int n, int last_bits, uint8_t *out, int *bits)
{
    *bits = 0;
#define SHORT(x) (out[0] = (x), *bits = 4, 1)
    if (n == 1 && last_bits == 7) {
        bool wakes = in[0] == 0x52, fits = (in[0] == 0x26 && c->state == SLEEPS) || (wakes && (c->state == SLEEPS || c->state == HALTED));
        if (!fits) { if (c->state != HALTED) card_off(c); return 0; }
        card_off(c);
        c->state = READY;
        out[0] = 0x04; out[1] = 0;
        return 2;
    }
    if (c->state == READY) {
        if (n >= 2 && in[0] == 0x93 && in[1] == 0x20) { memcpy(out, c->uid, 4); out[4] = c->block[0][4]; return 5; }
        if (n == 9 && in[0] == 0x93 && in[1] == 0x70 && !memcmp(in + 2, c->uid, 4) && crc_right(in, n)) { c->state = ACTIVE; out[0] = 0x08; return with_crc(out, 1); }
        card_off(c);
        return 0;
    }
    if (c->state != ACTIVE) return 0;
    if (!crc_right(in, n)) { card_off(c); return 0; }
    if (c->writes >= 0) {
        int at = c->writes;
        c->writes = -1;
        if (n != 18 || !at) return SHORT(0);          /* block 0 is made in the factory */
        memcpy(c->block[at], in, 16);
        return SHORT(10);
    }
    if (c->counts >= 0) {
        int how = c->counts, by = 0;
        c->counts = -1;
        for (int i = 0; i < 4 && n == 6; i++) by |= (int)((unsigned)in[i] << 8 * i);
        int was = 0;
        for (int i = 0; i < 4; i++) was |= (int)((unsigned)c->block[c->count_block][i] << 8 * i);
        unsigned now = how == 0xc0 ? (unsigned)was - (unsigned)by : how == 0xc1 ? (unsigned)was + (unsigned)by : (unsigned)was;
        for (int i = 0; i < 4; i++) c->value[i] = (uint8_t)(now >> 8 * i);
        return 0;
    }
    int at = in[1] & 63;
    if (in[0] == 0x50 && n == 4) { card_off(c); c->state = HALTED; return 0; }
    if (n != 4 || in[1] > 63 || c->sector != at / 4) return SHORT(4);          /* not allowed */
    switch (in[0]) {
    case 0x30: memcpy(out, c->block[at], 16); if (at % 4 == 3) memset(out, 0, 6); return with_crc(out, 16);      /* key A cannot be read */
    case 0xa0: c->writes = at; return SHORT(10);
    case 0xc0: case 0xc1: case 0xc2:
        for (int i = 0; i < 4; i++) if (c->block[at][i] != c->block[at][i + 8] || c->block[at][i] != (uint8_t)~c->block[at][i + 4]) return SHORT(4);      /* no value block */
        c->counts = in[0]; c->count_block = at;
        return SHORT(10);
    case 0xb0:
        for (int i = 0; i < 4; i++) { c->block[at][i] = c->block[at][i + 8] = c->value[i]; c->block[at][i + 4] = (uint8_t)~c->value[i]; }
        for (int i = 0; i < 4; i++) c->block[at][12 + i] = c->block[c->count_block][12 + i];
        return SHORT(10);
    }
    return SHORT(4);
}

/* ---------------- RC522 --------------------------------------------------- */
enum { SS, RC_SCK, RC_MOSI, RC_MISO, RC_IRQ, RC_GND, RC_RST, RC_VCC };
enum { R_COMMAND = 1, R_COM_ENABLE, R_DIV_ENABLE, R_COM_IRQ, R_DIV_IRQ, R_ERROR, R_STATUS1, R_STATUS2, R_FIFO, R_LEVEL, R_WATER, R_CONTROL, R_FRAMING, R_COLL, R_MODE = 0x11, R_TX_MODE, R_RX_MODE, R_TX_CONTROL,
    R_CRC_H = 0x21, R_CRC_L, R_TMODE = 0x2a, R_PRESCALER, R_RELOAD_H, R_RELOAD_L, R_COUNT_H, R_COUNT_L, R_VERSION = 0x37 };
enum { ANSWER, TIMEOUT };                     /* timers */
enum { TIMER_IRQ = 1, IDLE_IRQ = 16, RX_IRQ = 32, TX_IRQ = 64 };
typedef struct {
    uint8_t reg[64], fifo[64], answer[24];
    int     n, answer_n, answer_bits;
    bool    key_right, asks_key;
    int     bits, in, out, address, index;
    card_t  card;
} rc522_t;

static void rc_irq(ic_t *ic)
{
    IC_STATE(rc522_t, r);
    bool on = (r->reg[R_COM_IRQ] & r->reg[R_COM_ENABLE] & 0x7f) || (r->reg[R_DIV_IRQ] & r->reg[R_DIV_ENABLE] & 0x14);
    ic_drive(ic, RC_IRQ, on != (r->reg[R_COM_ENABLE] >> 7), IC_NS(50));
}
static void rc_reset(ic_t *ic)
{
    IC_STATE(rc522_t, r);
    memset(r->reg, 0, sizeof r->reg);
    r->reg[R_COMMAND] = 0x20; r->reg[R_COM_ENABLE] = 0x80; r->reg[R_COM_IRQ] = 0x14; r->reg[R_STATUS1] = 0x21; r->reg[R_WATER] = 8; r->reg[R_CONTROL] = 0x10;
    r->reg[R_COLL] = 0x80; r->reg[R_MODE] = 0x3f; r->reg[R_TX_CONTROL] = 0x80; r->reg[R_CRC_H] = r->reg[R_CRC_L] = 0xff; r->reg[R_VERSION] = 0x92;
    r->n = 0;
    ic_timer(ic, ANSWER, -1); ic_timer(ic, TIMEOUT, -1);
    rc_irq(ic);
}
static void rc_power(ic_t *ic)
{
    IC_STATE(rc522_t, r);
    r->bits = r->index = 0; r->out = -1;
    ic_release(ic, RC_MISO, 0);
    rc_reset(ic);
}

/* The card that lies on the reader now, or NULL. Another number is another card. */
static card_t *rc_card(ic_t *ic)
{
    IC_STATE(rc522_t, r);
    unsigned long number = strtoul(ic_text(ic, "uid"), NULL, 16);
    uint8_t uid[4] = { (uint8_t)(number >> 24), (uint8_t)(number >> 16), (uint8_t)(number >> 8), (uint8_t)number };
    if (memcmp(uid, r->card.uid, 4) || !r->card.block[0][5]) card_new(&r->card, uid);
    if (strcmp(ic_text(ic, "card"), "on_the_reader") || !(r->reg[R_TX_CONTROL] & 3)) { card_off(&r->card); return NULL; }
    return &r->card;
}

static void rc_wait(ic_t *ic, bool start)         /* the timer of the chip, which ends the waiting for an answer */
{
    IC_STATE(rc522_t, r);
    int scale = (r->reg[R_TMODE] & 15) << 8 | r->reg[R_PRESCALER], reload = r->reg[R_RELOAD_H] << 8 | r->reg[R_RELOAD_L];
    ic_timer(ic, TIMEOUT, start ? (ic_time)((reload + 1.0) * (2.0 * scale + 1) / 13.56e6 * 1e12) : -1);
}
static ic_time on_air(int bytes) { return IC_US(9.0 * 8 * bytes / 0.848 / 8 + 90); }         /* 106 kbit/s with parity, and the pause */

static void rc_send(ic_t *ic)
{
    IC_STATE(rc522_t, r);
    card_t *c = rc_card(ic);
    uint8_t sent[66];
    int n = r->n, last = r->reg[R_FRAMING] & 7;
    memcpy(sent, r->fifo, (size_t)n);
    r->n = 0;
    if (n && !last && r->reg[R_TX_MODE] & 0x80) n = with_crc(sent, n);
    r->reg[R_FRAMING] &= 0x7f;
    r->asks_key = false;
    r->answer_n = c && n ? card_answer(c, sent, n, last, r->answer, &r->answer_bits) : 0;
    r->reg[R_COM_IRQ] |= TX_IRQ;
    if (r->answer_n) ic_timer(ic, ANSWER, on_air(n + r->answer_n));
    if (r->reg[R_TMODE] & 0x80) rc_wait(ic, true);
    rc_irq(ic);
}
static void rc_command(ic_t *ic, int command)
{
    IC_STATE(rc522_t, r);
    ic_timer(ic, ANSWER, -1);
    if (command == 15) { rc_reset(ic); return; }
    if (command == 3) {
        static const unsigned START[] = { 0, 0x6363, 0xa671, 0xffff };
        unsigned crc = crc_a(r->fifo, r->n, START[r->reg[R_MODE] & 3]);
        r->n = 0;
        r->reg[R_CRC_H] = (uint8_t)(crc >> 8); r->reg[R_CRC_L] = (uint8_t)crc;
        r->reg[R_DIV_IRQ] |= 4;
        r->reg[R_STATUS1] |= 0x20;
    } else if (command == 14) {
        card_t *c = rc_card(ic);
        r->key_right = false;
        if (c && c->state == ACTIVE && r->n >= 12 && r->fifo[1] < 64 && !memcmp(r->fifo + 8, c->uid, 4)) {
            const uint8_t *trailer = c->block[r->fifo[1] / 4 * 4 + 3];
            r->key_right = !memcmp(r->fifo + 2, r->fifo[0] == 0x61 ? trailer + 10 : trailer, 6);
            if (r->key_right) c->sector = r->fifo[1] / 4; else card_off(c);
        }
        r->n = 0;
        r->asks_key = true;
        if (r->key_right) ic_timer(ic, ANSWER, IC_MS(1.5));
        if (r->reg[R_TMODE] & 0x80) rc_wait(ic, true);
    } else if (command == 2 || command == 1) { r->reg[R_COM_IRQ] |= IDLE_IRQ; r->reg[R_COMMAND] &= 0xf0; }
    else if (command == 4) rc_send(ic);
    rc_irq(ic);
}
static void rc_timer(ic_t *ic, int id)
{
    IC_STATE(rc522_t, r);
    if (id == TIMEOUT) r->reg[R_COM_IRQ] |= TIMER_IRQ;
    else {
        rc_wait(ic, false);
        if (r->asks_key) { r->reg[R_STATUS2] |= 8; r->reg[R_COMMAND] &= 0xf0; r->reg[R_COM_IRQ] |= IDLE_IRQ; }
        else {
            int n = r->answer_n - (r->reg[R_RX_MODE] & 0x80 && r->answer_n > 2 && !r->answer_bits ? 2 : 0);
            memcpy(r->fifo, r->answer, (size_t)n);
            r->n = n;
            r->reg[R_CONTROL] = (uint8_t)((r->reg[R_CONTROL] & 0xf8) | r->answer_bits);
            r->reg[R_COM_IRQ] |= RX_IRQ;
        }
    }
    rc_irq(ic);
}

static void rc_write(ic_t *ic, int at, uint8_t v)
{
    IC_STATE(rc522_t, r);
    switch (at) {
    case R_COMMAND: r->reg[at] = v & 0x3f; rc_command(ic, v & 15); return;
    case R_COM_IRQ: case R_DIV_IRQ: if (v & 0x80) r->reg[at] |= v & 0x7f; else r->reg[at] &= (uint8_t)~v; rc_irq(ic); return;
    case R_FIFO: if (r->n < 64) r->fifo[r->n++] = v; else r->reg[R_ERROR] |= 16; return;
    case R_LEVEL: if (v & 0x80) { r->n = 0; r->reg[R_ERROR] &= (uint8_t)~16; } return;
    case R_FRAMING: r->reg[at] = v; if (v & 0x80 && (r->reg[R_COMMAND] & 15) == 12) rc_send(ic); return;
    case R_STATUS2: r->reg[at] = (uint8_t)((r->reg[at] & v & 8) | (v & 0xc0)); if (!(v & 8)) r->card.sector = -1; return;
    case R_CONTROL: if (v & 0x40) rc_wait(ic, true); if (v & 0x80) rc_wait(ic, false); return;
    case R_ERROR: case R_STATUS1: case R_CRC_H: case R_CRC_L: case R_COUNT_H: case R_COUNT_L: case R_VERSION: return;
    case R_TX_CONTROL: r->reg[at] = v; if (!(v & 3)) card_off(&r->card); return;
    }
    r->reg[at] = v;
    if (at == R_COM_ENABLE || at == R_DIV_ENABLE) rc_irq(ic);
}
static uint8_t rc_read(rc522_t *r, int at)
{
    if (at == R_LEVEL) return (uint8_t)r->n;
    if (at != R_FIFO) return r->reg[at];
    if (!r->n) return 0;
    uint8_t b = r->fifo[0];
    memmove(r->fifo, r->fifo + 1, (size_t)--r->n);
    return b;
}
static void rc_edge(ic_t *ic, int pin, int level)
{
    IC_STATE(rc522_t, r);
    if (pin == RC_RST) { if (level) rc_power(ic); return; }
    if (pin == SS) { r->bits = r->index = r->in = 0; r->out = -1; ic_release(ic, RC_MISO, IC_NS(50)); return; }
    if (pin != RC_SCK || ic_read(ic, SS) || !ic_read(ic, RC_RST)) return;
    if (!level) { if (r->out >= 0) ic_drive(ic, RC_MISO, r->out >> (7 - (r->bits & 7)) & 1, IC_NS(25)); return; }
    r->in = (r->in << 1 | ic_read(ic, RC_MOSI)) & 0xff;
    if (++r->bits % 8) return;
    /* Reading: each byte is the next address, and its register comes with the byte after it. */
    int was = r->address;
    if (!r->index++ || was & 0x80) {
        r->address = r->in;
        r->out = r->in & 0x80 ? rc_read(r, r->in >> 1 & 63) : -1;
    } else rc_write(ic, was >> 1 & 63, (uint8_t)r->in);
}
static const ic_model_t rc522 = { .name = "RC522", .title = "Reader for RFID cards, SPI", .group = "Wireless", .pins = "SDA SCK MOSI MISO> IRQ> GND- RST 3V3+",
    .params = "card=away:away|on_the_reader uid=DEADBEEF:hex", .state_size = sizeof(rc522_t), .start = rc_power, .on_edge = rc_edge, .on_timer = rc_timer };

const ic_model_t *const wireless_models[] = { &hc05, &rc522, NULL };
