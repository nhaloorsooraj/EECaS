/*
 * parts.c - connects custom parts (behaviour.c) to the Pico and to each other.
 *
 * Nets are the wires between them. Each change of a net runs the rules of the parts on it, until all is
 * stable. So a part sees every edge of a Pico pin, and a chip can drive a chip. Buses are decoded here:
 * I2C, SPI and UART from the levels of their nets, and the Pico's hardware I2C through callbacks of the
 * core, which does not draw the waveform of that bus.
 */
#include "devices.h"
#include "../avr/atmega.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static double now_us(vcd_t *v) { return rp2040_time_us(v->sys); }

/* ---------------- nets ---------------------------------------------------- */
double net_source(vcd_t *v, int k, double *pull)
{
    double drive = NAN;
    *pull = NAN;
    for (int i = 0; i < v->n; i++) {
        if (v->dev[i].kind != PART) continue;
        int n;
        part_pin_t *p = behaviour_pins(v->dev[i].part, &n);
        for (int j = 0; j < n; j++) {
            if (p[j].net != k) continue;
            if (!isnan(p[j].drive) && !(drive <= p[j].drive)) drive = p[j].drive;      /* a low wins */
            if (!isnan(p[j].pull)) *pull = p[j].pull;
        }
    }
    return !isnan(drive) ? drive : v->net[k].rest;
}

void pad_volts(rp2040_t *e, int gpio, double volts)
{
    if (e->avr) atmega_pin_volts(e, gpio, volts);
    else if (gpio >= 26) e->adc.volts[gpio - 26] = volts;
}

static bool update_nets(vcd_t *v)
{
    bool changed = false, listeners = v->n > 0;
    double now = now_us(v);
    gpio_t *g = &v->sys->gpio;
    circuit_sync(v);
    for (int k = 0; k < v->nets; k++) {
        net_t *n = &v->net[k];
        double pull, volts = n->node >= 0 ? icsim_volts(v->sim, n->node) : net_source(v, k, &pull);
        if (n->node < 0 && isnan(volts)) volts = pull;
        bool high = n->pad && !isnan(volts) ? icsim_level(n->pad) : volts > HIGH_VOLTS;
        if (n->gpio >= 0) {
            int send = isnan(volts) ? -1 : high;
            if (send != n->sent) { n->sent = send; gpio_drive(v->sys, n->gpio, send); }
            pad_volts(v->sys, n->gpio, isnan(volts) ? -1 : volts);
            bool pulled = isnan(volts) && (g->pads[n->gpio] & 12);                     /* by the Pico itself */
            if (n->node < 0 && ((g->oe >> n->gpio & 1) || pulled)) { high = v->last >> n->gpio & 1; volts = high ? high_volts(v->sys) : 0; }
        }
        if ((volts == n->volts || (isnan(volts) && isnan(n->volts))) && high == n->high) continue;
        n->volts = volts;
        if (high) n->top = volts;
        if (high != n->high) {
            if (high) { n->period = n->rose > 0 ? now - n->rose : 0; n->rose = now; }
            else { n->pulse = now - n->rose; n->fell = now; }
            n->high = high;
        }
        n->changed = true;
        changed = changed || listeners;      /* chips in the engine look for themselves */
    }
    return changed;
}

static void show_nets(vcd_t *v, dev_t_ *d)
{
    int n;
    part_pin_t *p = behaviour_pins(d->part, &n);
    double now = now_us(v);
    for (int j = 0; j < n; j++) {
        net_t *k = &v->net[p[j].net];
        double since = now - fmax(k->rose, k->fell);
        p[j].volts = k->volts; p[j].high = k->high; p[j].top = k->top;
        p[j].pulse = k->pulse; p[j].period = k->period;
        p[j].duty = k->period > 0 && since < fmax(2.5 * k->period, 5e4) ? fmin(k->pulse / k->period, 1) : k->high;
    }
    behaviour_set_time(d->part, now);
}

/* ---------------- buses --------------------------------------------------- */
static bool level(dev_t_ *d, int pin)
{
    int n;
    return pin >= 0 && behaviour_pins(d->part, &n)[pin].high;
}
static void drive(dev_t_ *d, int pin, double volts)
{
    int n;
    if (pin >= 0) behaviour_pins(d->part, &n)[pin].drive = volts;
}
static void fire(dev_t_ *d, int event, int byte)
{
    behaviour_bus_byte(d->part, byte, d->index);
    behaviour_fire(d->part, event, -1);
}

static void part_i2c(dev_t_ *d, const struct bus_pins *b, int was, int now)
{
    bool scl0 = was & 2, scl1 = now & 2, sda0 = was & 1, sda1 = now & 1;
    if (scl0 && scl1) {                                  /* START or STOP */
        if (sda0 == sda1) return;
        if (d->got_addr && sda1) fire(d, ON_I2C_STOP, -1);
        d->bits = sda1 ? -1 : 0; d->shift = 0; d->got_addr = d->acking = d->reading = false;
        drive(d, b->pin[0], NAN);
        return;
    }
    if (d->bits < 0 || scl0 == scl1) return;
    if (scl1) {
        if (!d->acking) { if (!d->reading) d->shift = (d->shift << 1 | sda1) & 0xff; d->bits++; }
        else if (d->reading && d->index && sda1) d->bits = -1;                         /* the master wants no more */
        return;
    }
    if (d->acking) {                                     /* the bit after a byte is over */
        d->acking = false; d->bits = 0;
        drive(d, b->pin[0], NAN);
        if (d->reading) { fire(d, ON_I2C_SEND, -1); d->shift = behaviour_reply(d->part); d->index++; }
    } else if (d->bits == 8) {
        d->acking = true;
        drive(d, b->pin[0], NAN);
        if (d->reading) return;                          /* the master answers */
        if (!d->got_addr) {
            int address;
            behaviour_i2c(d->part, &address);
            if (d->shift >> 1 != address) { d->bits = -1; return; }
            d->got_addr = true; d->index = 0;
            fire(d, ON_I2C_START, -1);
            d->reading = d->shift & 1;
        } else { fire(d, ON_I2C_RECEIVE, d->shift); d->index++; }
        drive(d, b->pin[0], 0);
        return;
    }
    if (d->reading) drive(d, b->pin[0], d->shift >> (7 - d->bits) & 1 ? NAN : 0);
}

static void part_spi(dev_t_ *d, const struct bus_pins *b, int mode, int was, int now)
{
    bool cs0 = was & 8, cs1 = now & 8, sck0 = was & 1, sck1 = now & 1, has_cs = b->pin[3] >= 0;
    if (has_cs && cs0 != cs1) {
        if (cs1) { fire(d, ON_SPI_STOP, -1); drive(d, b->pin[2], NAN); return; }
        d->index = d->spi_bits = d->spi_in = 0;
        fire(d, ON_SPI_START, -1);
        d->spi_out = behaviour_reply(d->part);
        if (!(mode & 1)) drive(d, b->pin[2], d->spi_out & 0x80 ? high_volts(d->sys) : 0);
    }
    if ((has_cs && cs1) || sck0 == sck1) return;
    bool leading = sck1 != (mode >> 1 & 1);
    if (leading == !(mode & 1)) {                        /* the edge on which data is read */
        d->spi_in = (d->spi_in << 1 | (now >> 1 & 1)) & 0xff;
        if (++d->spi_bits < 8) return;
        d->spi_bits = 0;
        fire(d, ON_SPI_RECEIVE, d->spi_in);
        d->index++;
        d->spi_out = behaviour_reply(d->part);
    } else drive(d, b->pin[2], d->spi_out >> (7 - d->spi_bits) & 1 ? high_volts(d->sys) : 0);
}

static void part_buses(vcd_t *v, dev_t_ *d)
{
    int mode;
    double baud;
    const struct bus_pins *b;
    if ((b = behaviour_i2c(d->part, NULL))) {
        int was = d->i2c_was, now = d->i2c_was = level(d, b->pin[0]) | level(d, b->pin[1]) << 1;
        if (was != now) part_i2c(d, b, was, now);
    }
    if ((b = behaviour_spi(d->part, &mode))) {
        int was = d->spi_was, now = d->spi_was = level(d, b->pin[0]) | level(d, b->pin[1]) << 1 | level(d, b->pin[3]) << 3;
        if (was != now) part_spi(d, b, mode, was, now);
    }
    if ((b = behaviour_uart(d->part, &baud)) && b->pin[0] >= 0 && !d->rx_at) {
        bool high = level(d, b->pin[0]);
        if (!high && d->rx_bit) { d->rx_at = now_us(v) + 1.5e6 / baud; d->rx_bit = d->rx_byte = 0; }   /* start bit */
        else d->rx_bit = high;
    }
}

static void part_uart(vcd_t *v, dev_t_ *d)
{
    double baud, now = now_us(v);
    const struct bus_pins *b = behaviour_uart(d->part, &baud);
    if (!b) return;
    if (d->rx_at > 0 && now >= d->rx_at) {               /* the middle of a bit */
        bool high = level(d, b->pin[0]);
        if (d->rx_bit < 8) { d->rx_byte |= high << d->rx_bit++; d->rx_at += 1e6 / baud; }
        else {
            d->rx_at = 0; d->rx_bit = high; d->index = 0;
            if (high) fire(d, ON_UART_RECEIVE, d->rx_byte);
        }
    }
    if (b->pin[1] < 0) return;
    if (!d->tx_at) {
        d->tx_byte = behaviour_uart_next(d->part);
        if (d->tx_byte < 0) { drive(d, b->pin[1], high_volts(d->sys)); return; }
        d->tx_bit = 0; d->tx_at = now;
    }
    if (now < d->tx_at) return;
    drive(d, b->pin[1], d->tx_bit > 8 || (d->tx_bit && d->tx_byte >> (d->tx_bit - 1) & 1) ? high_volts(d->sys) : 0);
    d->tx_at = d->tx_bit++ == 10 ? 0 : d->tx_at + 1e6 / baud;
}

/* ---------------- rules --------------------------------------------------- */
/* Lets the parts react to each other until nothing changes any more. */
void parts_settle(vcd_t *v)
{
    if (v->busy || v->fresh) return;
    v->busy = true;
    for (int pass = 0; update_nets(v) && pass < 1010; pass++) {
        bool was[MAX_PINS], moved[MAX_NETS];
        for (int k = 0; k < v->nets; k++) { moved[k] = v->net[k].changed; v->net[k].changed = false; }
        for (int i = 0; i < v->n; i++) {
            dev_t_ *d = &v->dev[i];
            if (d->kind != PART || !d->started) continue;
            int n;
            bool any = false;
            part_pin_t *p = behaviour_pins(d->part, &n);
            for (int j = 0; j < n; j++) { was[j] = p[j].high; any = any || moved[p[j].net]; }
            if (!any) continue;
            if (pass >= 1000) { behaviour_fail(d->part, "the pins keep changing each other without end"); continue; }
            show_nets(v, d);
            part_buses(v, d);
            for (int j = 0; j < n; j++) {
                if (p[j].high == was[j]) continue;
                behaviour_fire(d->part, p[j].high ? ON_RISE : ON_FALL, j);
                behaviour_fire(d->part, ON_CHANGE, j);
            }
            behaviour_follow(d->part);
        }
    }
    v->busy = false;
}

/* The hardware I2C block. It reaches the part only while these pins are given to it. */
static void ready(dev_t_ *d) { show_nets(d->sys->vcd, d); }
static void done(dev_t_ *d) { behaviour_follow(d->part); parts_settle(d->sys->vcd); }
static bool hw_start(void *ctx, bool reading)
{
    dev_t_ *d = ctx;
    gpio_t *g = &d->sys->gpio;
    if ((g->ctrl[d->sda] & 0x1f) != 3 || (g->ctrl[d->scl] & 0x1f) != 3) return false;
    (void)reading;
    d->index = 0;
    ready(d); fire(d, ON_I2C_START, -1); done(d);
    return true;
}
static bool hw_write(void *ctx, uint8_t byte, bool first)
{
    dev_t_ *d = ctx;
    (void)first;
    ready(d); fire(d, ON_I2C_RECEIVE, byte); d->index++; done(d);
    return true;
}
static uint8_t hw_read(void *ctx)
{
    dev_t_ *d = ctx;
    ready(d); fire(d, ON_I2C_SEND, -1);
    uint8_t reply = (uint8_t)behaviour_reply(d->part);
    d->index++; done(d);
    return reply;
}
static void hw_stop(void *ctx) { dev_t_ *d = ctx; ready(d); fire(d, ON_I2C_STOP, -1); done(d); }

void parts_attach(i2c_dev_t *t) { t->on_start = hw_start; t->on_write = hw_write; t->on_read = hw_read; t->on_stop = hw_stop; }

/* ---------------- time ---------------------------------------------------- */
static double parts_next(vcd_t *v)
{
    double t = INFINITY, baud;
    for (int i = 0; i < v->n; i++) {
        dev_t_ *d = &v->dev[i];
        if (d->kind != PART) continue;
        t = fmin(t, behaviour_next(d->part));
        if (d->rx_at > 0) t = fmin(t, d->rx_at);
        if (d->tx_at > 0) t = fmin(t, d->tx_at);
        else if (behaviour_uart(d->part, &baud)) t = fmin(t, now_us(v) + 100);
    }
    return t;
}

/* When emu_run_us has to stop for a timer of a part. */
double emu_devices_next(emu_t *e)
{
    vcd_t *v = e->vcd;
    if (!v) return INFINITY;
    parts_start(v);
    return fmin(parts_next(v), circuit_next(v));
}

/* `follow`: also runs the rules that always hold, as they may depend on time. */
void emu_devices_tick(emu_t *e, bool follow)
{
    vcd_t *v = e->vcd;
    if (!v) return;
    double now = now_us(v);
    if (!follow && !circuit_advance(v) && parts_next(v) > now) return;
    parts_settle(v);
    for (int i = 0; i < v->n; i++) {
        dev_t_ *d = &v->dev[i];
        if (d->kind != PART) continue;
        show_nets(v, d);
        part_uart(v, d);
        for (int guard = 0; behaviour_next(d->part) <= now && guard < 1000; guard++) {
            behaviour_timers(d->part);
            behaviour_follow(d->part);
            parts_settle(v);
            show_nets(v, d);
        }
        if (!follow) continue;
        behaviour_follow(d->part);
        if (!behaviour_i2c(d->part, &d->addr)) continue;      /* the address may depend on pins */
        for (int b = 0; b < 2; b++)
            for (int k = 0; k < I2C_DEVS; k++) if (e->i2c[b].dev[k].ctx == d) e->i2c[b].dev[k].addr = (uint8_t)d->addr;
    }
    if (follow) circuit_addresses(v);
    parts_settle(v);
}

/* ---------------- setting up ---------------------------------------------- */
static int hex(char c) { return c <= '9' ? c - '0' : (c | 32) - 'a' + 10; }
void url_decode(char *s)                              /* %20 and the like */
{
    char *out = s;
    for (; *s; s++) {
        if (*s == '%' && s[1] && s[2]) { *out++ = (char)(hex(s[1]) << 4 | hex(s[2])); s += 2; }
        else *out++ = *s;
    }
    *out = 0;
}

int find_net(vcd_t *v, vcd_t *old, int id, int gpio)
{
    int k = 0;
    while (k < v->nets && v->net[k].id != id) k++;
    if (k == MAX_NETS) return 0;
    if (k < v->nets) return k;
    net_t *m = &v->net[v->nets++];
    memset(m, 0, sizeof *m);
    m->id = id; m->gpio = gpio >= 0 && gpio < emu_pins(v->sys) ? gpio : -1; m->rest = m->volts = NAN; m->sent = -2; m->top = high_volts(v->sys); m->node = -1;
    for (int q = 0; old && q < old->nets; q++) if (old->net[q].id == id) m->rest = old->net[q].rest;
    if (m->gpio >= 0) v->pads |= PIN(m->gpio);
    return k;
}

/* part <supply volts> <net>:<gpio>,... <name> <pin names> <code> */
bool part_parse(vcd_t *v, vcd_t *old, dev_t_ *d, char *s)
{
    double supply;
    int skip = 0, n;
    memset(d, 0, sizeof *d);
    if (sscanf(s, "part %lf %n", &supply, &skip) != 1 || !skip) return false;
    char *wires = s + skip, *key = strchr(wires, ' ');
    if (!key) return false;
    *key++ = 0;
    for (int i = 0; old && i < old->n; i++)
        if (old->dev[i].key && old->dev[i].part && !strcmp(old->dev[i].key, key)) { *d = old->dev[i]; old->dev[i].key = NULL; old->dev[i].part = NULL; break; }
    if (!d->part) {
        char *names = strchr(key, ' '), *code = names ? strchr(names + 1, ' ') : NULL, err[200], *copy = strdup(key);
        if (code) {
            *code++ = 0;
            url_decode(++names); url_decode(code);
            d->part = behaviour_new(names, code, supply, err, sizeof err);
        }
        if (!d->part) { free(copy); return false; }
        d->key = copy;
        d->bits = -1; d->rx_bit = 1;
    }
    d->kind = PART; d->sda = d->scl = -1; d->sys = v->sys;
    part_pin_t *p = behaviour_pins(d->part, &n);
    for (int j = 0; j < n; j++) {
        int id = -1000 - j - MAX_PINS * v->n, gpio = -1;
        if (wires && *wires) sscanf(wires, "%d:%d", &id, &gpio);
        wires = wires ? strchr(wires, ',') : NULL;
        if (wires) wires++;
        p[j].net = find_net(v, old, id, gpio);
    }
    const struct bus_pins *b = behaviour_i2c(d->part, NULL);
    if (b) { d->sda = v->net[p[b->pin[0]].net].gpio; d->scl = v->net[p[b->pin[1]].net].gpio; }
    return true;
}

void parts_start(vcd_t *v)
{
    if (!v->fresh) return;
    v->fresh = false;
    update_nets(v);                                      /* levels that exist at power on are no edges */
    for (int k = 0; k < v->nets; k++) v->net[k].changed = false;
    for (int i = 0; i < v->n; i++) {
        dev_t_ *d = &v->dev[i];
        if (d->kind != PART) continue;
        show_nets(v, d);
        if (!d->started) {
            int mode;
            const struct bus_pins *b;
            d->i2c_was = 3; d->spi_was = 8;
            if ((b = behaviour_i2c(d->part, NULL))) d->i2c_was = level(d, b->pin[0]) | level(d, b->pin[1]) << 1;
            if ((b = behaviour_spi(d->part, &mode)) && b->pin[3] >= 0) d->spi_was = level(d, b->pin[0]) | level(d, b->pin[1]) << 1 | 8;
            d->started = true;
            behaviour_start(d->part, now_us(v));
        }
        behaviour_i2c(d->part, &d->addr);
    }
    parts_settle(v);
}

/* "id:volts id:volts ...", "-" for nothing: what the rest of the circuit puts on the parts' nets */
void emu_set_nets(emu_t *e, const char *text)
{
    vcd_t *v = e->vcd;
    int id, used;
    char value[32];
    if (!v) return;
    while (sscanf(text, " %d:%31s%n", &id, value, &used) == 2) {
        for (int k = 0; k < v->nets; k++) if (v->net[k].id == id) v->net[k].rest = !strcmp(value, "-") ? NAN : atof(value);
        text += used;
    }
    parts_start(v);
    parts_settle(v);
}

void emu_device_input(emu_t *e, int i, const char *name, double value)
{
    vcd_t *v = e->vcd;
    if (!v || i < 0 || i >= v->n || v->dev[i].kind != PART) return;
    parts_start(v);
    show_nets(v, &v->dev[i]);
    behaviour_input(v->dev[i].part, name, value);
    behaviour_follow(v->dev[i].part);
    parts_settle(v);
}

const char *emu_check_behaviour(const char *names, const char *code)
{
    static char err[200];
    err[0] = 0;
    behaviour_free(behaviour_new(names, code, 3.3, err, sizeof err));
    return err;
}

/* ---------------- what the workbench shows -------------------------------- */
int part_frame(dev_t_ *d, uint32_t *version, int *w, int *h, int *flags, uint8_t *buf, int max)
{
    part_look_t look = behaviour_look(d->part);
    int size = look.width * look.height * 3;
    if (!size || size > max || look.version == *version) return 0;
    *version = look.version; *w = look.width; *h = look.height; *flags = 7;
    memcpy(buf, look.pixels, (size_t)size);
    return size;
}

static int quote(char *out, const char *s)               /* a JSON string */
{
    int n = 0;
    out[n++] = '"';
    for (; *s; s++) {
        if (*s == '"' || *s == '\\') out[n++] = '\\';
        if ((unsigned char)*s >= 32) out[n++] = *s;
    }
    out[n++] = '"';
    return n;
}

/* {"1": {"angle": 0, "light": 0, "color": -1, "text": "", "error": "", "pins": {"2": 3.3}, "pulls": {}}} by device and pin index */
int emu_device_states(emu_t *e, char *out, int max)
{
    vcd_t *v = e->vcd;
    int n = 0;
    const char *comma = "";
    if (max < 8000) return 0;
    if (v) parts_start(v);
    out[n++] = '{';
    for (int i = 0; v && i < v->n && n < max - 8000; i++) {
        if (v->dev[i].kind != PART) continue;
        int pins;
        show_nets(v, &v->dev[i]);
        part_pin_t *p = behaviour_pins(v->dev[i].part, &pins);
        part_look_t look = behaviour_look(v->dev[i].part);
        n += sprintf(out + n, "%s\"%d\":{\"angle\":%.2f,\"light\":%.3f,\"color\":%d,\"text\":", comma, i, look.angle, look.light, look.color);
        n += quote(out + n, look.text);
        n += sprintf(out + n, ",\"error\":");
        n += quote(out + n, look.error);
        for (int weak = 0; weak < 2; weak++) {
            const char *c = "";
            n += sprintf(out + n, weak ? ",\"pulls\":{" : ",\"pins\":{");
            for (int j = 0; j < pins; j++) {
                double volts = weak ? p[j].pull : p[j].drive;
                if (isnan(volts)) continue;
                n += sprintf(out + n, "%s\"%d\":%.3f", c, j, fmax(-1000, fmin(1000, volts)));
                c = ",";
            }
            out[n++] = '}';
        }
        out[n++] = '}';
        comma = ",";
    }
    if (v && v->sim) { n += sprintf(out + n, "%s", comma); n += circuit_states(v, out + n, max - n - 2); }
    out[n++] = '}';
    out[n] = 0;
    return n;
}
