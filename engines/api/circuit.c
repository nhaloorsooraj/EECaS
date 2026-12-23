/*
 * circuit.c - runs the circuit around the Pico in the IC engine (engines/icsim/), in step with the emulator.
 *
 * Every net that the engine shares with the Pico has a port P<net>: the pad with its resistance. Nets that custom parts
 * drive, or another Pico, have a port X<net>. parts.c reads the voltages back for pins and parts.
 */
#include "devices.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* === CONTROL KNOBS === */
#define PAD_OHMS      35.0                    /* of a GPIO at its usual strength, RP2040 datasheet 2.19 */
#define PAD_PULL_OHMS 50000.0
#define PART_OHMS     25.0                    /* of a custom part's output, and of its weak outputs */
#define PART_PULL_OHMS 4700.0

static ic_time now_ps(vcd_t *v) { return (ic_time)v->sys->time_ps; }
static double us(ic_time t) { return (double)t / 1e6; }

static void set_ports(vcd_t *v)
{
    gpio_t *g = &v->sys->gpio;
    double high = high_volts(v->sys);
    for (int k = 0; k < v->nets; k++) {
        net_t *n = &v->net[k];
        if (n->pad) {
            uint32_t pulls = g->pads[n->gpio] & 12;                    /* PUE 8, PDE 4 */
            if (g->oe >> n->gpio & 1) icsim_port(n->pad, g->out >> n->gpio & 1 ? high : 0, PAD_OHMS);
            else icsim_port(n->pad, pulls == 8 ? high : pulls == 4 ? 0 : NAN, PAD_PULL_OHMS);
        }
        if (n->other) {
            double pull, volts = net_source(v, k, &pull);
            if (!isnan(volts)) icsim_port(n->other, volts, PART_OHMS); else icsim_port(n->other, pull, PART_PULL_OHMS);
        }
    }
}

/* Brings the circuit to the present. If it has something to do before the emulator planned to stop, that stops earlier. */
void circuit_sync(vcd_t *v)
{
    if (!v->sim) return;
    icsim_run(v->sim, now_ps(v));
    set_ports(v);
    icsim_run(v->sim, now_ps(v));
    if (us(icsim_next(v->sim)) < v->planned) v->sys->yield = true;
}

bool circuit_advance(vcd_t *v)
{
    if (!v->sim) return true;
    unsigned before = icsim_events(v->sim);
    icsim_run(v->sim, now_ps(v));
    for (int k = 0; k < v->nets; k++) {
        net_t *n = &v->net[k];
        if (n->pad) pad_volts(v->sys, n->gpio, fmax(icsim_volts(v->sim, n->node), -1));
    }
    return icsim_events(v->sim) != before;
}

double circuit_next(vcd_t *v) { return v->sim && icsim_next(v->sim) != IC_NEVER ? us(icsim_next(v->sim)) : INFINITY; }

/* circuit <net>:<gpio>,... <text for icsim_read, %-encoded> */
void circuit_parse(vcd_t *v, vcd_t *old, char *line)
{
    char *wires = line + strlen("circuit "), *text = strchr(wires, ' '), name[24];
    int id, gpio, used;
    if (!text) return;
    *text++ = 0;
    url_decode(text);
    v->sim = icsim_read(text, v->problem, sizeof v->problem);
    while (sscanf(wires, "%d:%d%n", &id, &gpio, &used) == 2) {
        net_t *n = &v->net[find_net(v, old, id, gpio)];
        snprintf(name, sizeof name, "n%d", id);
        n->node = icsim_net(v->sim, name);
        snprintf(name, sizeof name, "P%d", id);
        n->pad = n->gpio >= 0 ? icsim_part(v->sim, name) : NULL;
        snprintf(name, sizeof name, "X%d", id);
        n->other = icsim_part(v->sim, name);
        wires += used;
        if (*wires == ',') wires++;
    }
}

/* ---------------- the hardware I2C block, which draws no waveform --------- */
static bool i2c_here(chip_t *c)
{
    gpio_t *g = &c->v->sys->gpio;
    return (g->ctrl[c->sda] & 0x1f) == 3 && (g->ctrl[c->scl] & 0x1f) == 3;
}
static bool chip_start(void *ctx, bool reading)
{
    chip_t *c = ctx;
    if (!i2c_here(c)) return false;
    parts_settle(c->v);
    c->index = 0;
    return icsim_i2c(c->ic)->start(c->ic, c->dev->addr, reading);
}
static bool chip_write(void *ctx, uint8_t byte, bool first)
{
    chip_t *c = ctx;
    (void)first;
    circuit_sync(c->v);
    icsim_i2c(c->ic)->write(c->ic, byte, c->index++);
    parts_settle(c->v);
    return true;
}
static uint8_t chip_read(void *ctx)
{
    chip_t *c = ctx;
    circuit_sync(c->v);
    uint8_t byte = icsim_i2c(c->ic)->read(c->ic, c->index++);
    parts_settle(c->v);
    return byte;
}
static void chip_stop(void *ctx)
{
    chip_t *c = ctx;
    if (icsim_i2c(c->ic)->stop) icsim_i2c(c->ic)->stop(c->ic);
    parts_settle(c->v);
}

static int gpio_at(vcd_t *v, int node)
{
    for (int k = 0; k < v->nets; k++) if (v->net[k].node == node) return v->net[k].gpio;
    return -1;
}

void circuit_start(vcd_t *v, vcd_t *old)
{
    if (!v->sim) return;
    set_ports(v);
    icsim_ready(v->sim, old ? old->sim : NULL, now_ps(v));
    for (int i = 0; !v->sys->avr && i < icsim_parts(v->sim) && v->chips < MAX_CHIPS; i++) {      /* an AVR draws its bits */
        ic_t *ic = icsim_part_at(v->sim, i);
        const ic_i2c_t *bus = icsim_i2c(ic);
        if (!bus) continue;
        int sda = gpio_at(v, icsim_pin_node(ic, bus->sda)), scl = gpio_at(v, icsim_pin_node(ic, bus->scl));
        if (sda < 0 || scl < 0 || (sda & 1) || !(scl & 1) || ((sda ^ scl) & 2)) continue;      /* pins the hardware I2C can use */
        int b = sda >> 1 & 1;
        if (!i2c_attach(v->sys, b, 3, 0)) continue;
        for (int k = 0; k < I2C_DEVS; k++) {
            i2c_dev_t *d = &v->sys->i2c[b].dev[k];
            if (d->type != 3 || d->ctx) continue;
            chip_t *c = &v->chip[v->chips++];
            *c = (chip_t){ v, ic, d, sda, scl, 0 };
            d->ctx = c;
            d->on_start = chip_start; d->on_write = chip_write; d->on_read = chip_read; d->on_stop = chip_stop;
            break;
        }
    }
    circuit_addresses(v);
}

/* The address of a chip may depend on its pins. */
void circuit_addresses(vcd_t *v)
{
    for (int i = 0; i < v->chips; i++) {
        int a = 0;
        while (a < 128 && !icsim_i2c(v->chip[i].ic)->start(v->chip[i].ic, a, false)) a++;
        v->chip[i].dev->addr = (uint8_t)(a & 127);
    }
}

/* ---------------- what the workbench shows -------------------------------- */
/* ,"circuit":{"nets":{"12":3.3,"13":"short"},"parts":{"M1":{"note":"","rpm":200,"turns":1.5}}} */
int circuit_states(vcd_t *v, char *out, int max)
{
    int n = 0;
    const char *comma = "";
    if (!v->sim) return 0;
    n += snprintf(out, (size_t)max, "\"circuit\":{\"problem\":\"%s\",\"nets\":{", v->problem);
    for (int i = 0; i < icsim_nets(v->sim) && n < max - 200; i++) {
        const char *name = icsim_net_name(v->sim, i) + 1;
        int node = icsim_net(v->sim, name - 1);
        double volts = icsim_volts(v->sim, node);
        if (icsim_shorted(v->sim, node)) n += sprintf(out + n, "%s\"%s\":\"short\"", comma, name);
        else if (!isnan(volts)) n += sprintf(out + n, "%s\"%s\":%.3f", comma, name, fmax(-1000, fmin(1000, volts)));
        else continue;
        comma = ",";
    }
    n += sprintf(out + n, "},\"parts\":{");
    comma = "";
    for (int i = 0; i < icsim_parts(v->sim) && n < max - 2600; i++) {
        static const char *const VALUES[] = { "rpm", "turns", "amps", "hertz", "count" };
        ic_t *ic = icsim_part_at(v->sim, i);
        double value[5];
        bool any = *icsim_note(ic) != 0;
        for (int k = 0; k < 5; k++) any |= !isnan(value[k] = icsim_value(ic, VALUES[k]));
        char said[1024];
        int letters = icsim_talk(ic, said, sizeof said);
        if ((!any && letters < 0) || strchr(icsim_name(ic), '/')) continue;
        n += sprintf(out + n, "%s\"%s\":{\"note\":\"%s\"", comma, icsim_name(ic), icsim_note(ic));
        for (int k = 0; k < 5; k++) if (!isnan(value[k])) n += sprintf(out + n, ",\"%s\":%.10g", VALUES[k], value[k]);
        if (letters >= 0) {                   /* in hex, since it may be anything */
            n += sprintf(out + n, ",\"talk\":\"");
            for (int k = 0; k < letters; k++) n += sprintf(out + n, "%02x", (unsigned char)said[k]);
            out[n++] = '"';
        }
        out[n++] = '}';
        comma = ",";
    }
    return n + sprintf(out + n, "}}");
}

/* What the user says to a chip, such as the text typed on a phone. */
void emu_part_hear(emu_t *e, const char *part, const char *bytes, int n)
{
    vcd_t *v = e->vcd;
    ic_t *ic = v && v->sim ? icsim_part(v->sim, part) : NULL;
    if (!ic) return;
    circuit_sync(v);
    icsim_hear(ic, bytes, n);
    parts_settle(v);
}

int emu_models(char *json, int max) { return icsim_describe(json, max); }
