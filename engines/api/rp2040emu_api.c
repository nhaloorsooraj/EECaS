/* rp2040emu_api.c - thin embedding API over the emulator core. */
#include "rp2040emu_api.h"
#include "../rp2040/rp2040.h"
#include "devices.h"
#include "../avr/atmega.h"
#include "../debug/debug.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

static char err[256];

const char *emu_error(void) { return err; }

emu_t *emu_open(const char *firmware, const char *chip)
{
    rp2040_t *sys = rp2040_create(FLASH_DEFAULT_SIZE);
    if (!sys) { snprintf(err, sizeof err, "out of memory"); return NULL; }
    sys->uart[0].out = sys->uart[1].out = NULL;    /* console goes to the ring buffer only */
    sys->allow_reboot = true;
    if (firmware && *firmware && atmega_is_firmware(firmware)) {
        rp2040_reset(sys, true);
        if (!atmega_open(sys, firmware, chip)) {
            snprintf(err, sizeof err, "%s does not fit an ATmega328P", firmware);
            rp2040_destroy(sys);
            return NULL;
        }
        sys->debug = debug_open(sys, firmware);
        err[0] = 0;
        return sys;
    }
    if (firmware && *firmware) {
        load_info_t info;
        if (!load_file(sys, firmware, &info)) {
            snprintf(err, sizeof err, "cannot load %s", firmware);
            rp2040_destroy(sys);
            return NULL;
        }
    }
    rp2040_reset(sys, true);
    if (firmware && *firmware) sys->debug = debug_open(sys, firmware);
    err[0] = 0;
    return sys;
}

void emu_close(emu_t *e) { if (e) { debug_close(e->debug); scope_forget(e); logic_forget(e); atmega_close(e); rp2040_destroy(e); } }
void emu_reset(emu_t *e) { if (e->avr) atmega_reset(e); else rp2040_reset(e, true); if (e->debug) debug_reset(e->debug); }
double emu_time_us(emu_t *e) { return rp2040_time_us(e); }

double emu_devices_next(emu_t *e);                /* parts.c */
void emu_devices_tick(emu_t *e, bool follow);

static void run_until(emu_t *e, double target)
{
    if (e->avr) atmega_run(e, target);
    /* the clock can change while running (boot runs from the ring oscillator) */
    else while (!e->stop && !e->yield && rp2040_time_us(e) < target) {
        uint64_t c = (uint64_t)((target - rp2040_time_us(e)) * (e->sys_hz / 1e6)) + 1;
        if (c > 1000000) c = 1000000;
        rp2040_run(e, c);
    }
    /* time goes on for custom parts when the chip has stopped or is blank */
    if (e->stop && (e->vcd || scope_next(e) < INFINITY) && rp2040_time_us(e) < target) e->time_ps = (uint64_t)(target * 1e6) + 1;
}

/* Ends early when a pin that is joined to another chip changes. */
void emu_advance(emu_t *e, double target)
{
    if (e->stop && e->gpio.linked && rp2040_time_us(e) < target && !e->vcd) e->time_ps = (uint64_t)(target * 1e6) + 1;      /* the others go on */
    while ((!e->stop || e->vcd || scope_next(e) < INFINITY) && rp2040_time_us(e) < target) {     /* stop where a custom part has something to do */
        double sample = scope_next(e), next = fmin(emu_devices_next(e), sample);
        e->yield = false;
        if (e->vcd) e->vcd->planned = fmin(next, target);
        run_until(e, fmin(next, target));
        if ((e->link_changed && e->gpio.linked) || e->held) return;
        if (e->yield) continue;                                      /* the circuit has something to do sooner */
        if (next <= target) emu_devices_tick(e, false);
        if (sample <= target) scope_tick(e);
        if (e->link_changed && e->gpio.linked) return;
    }
}

void emu_run_us(emu_t *e, double us)
{
    if (e->held) return;
    emu_advance(e, rp2040_time_us(e) + us);
    emu_devices_tick(e, true);
}

/* us: before that no pin changes by itself. */
double emu_quiet_until(emu_t *e)
{
    uint64_t ps = e->avr ? 0 : rp2040_quiet_until(e);
    double t = e->stop ? INFINITY : e->avr ? atmega_quiet_until(e) : ps == UINT64_MAX ? INFINITY : (double)ps / 1e6;
    return fmin(t, emu_devices_next(e));
}

int emu_pins(emu_t *e) { return e->avr ? PINS : NUM_GPIO; }
uint32_t emu_gpio_out(emu_t *e, int from)   { return (uint32_t)(e->gpio.out >> from); }
uint32_t emu_gpio_oe(emu_t *e, int from)    { return (uint32_t)(e->gpio.oe >> from); }
uint32_t emu_gpio_level(emu_t *e, int from) { return (uint32_t)(e->gpio.level >> from); }
bool emu_device_owns(emu_t *e, int pin);          /* devices.c */
void emu_gpio_drive(emu_t *e, int pin, int level) { if (!emu_device_owns(e, pin)) gpio_drive(e, pin, level); }
void emu_adc_volts(emu_t *e, int channel, double volts) { if (e->avr) atmega_analog(e, channel, volts); else if (channel >= 0 && channel < 4 && !emu_device_owns(e, 26 + channel)) e->adc.volts[channel] = volts; }

uint32_t emu_gpio_pulls(emu_t *e, int up, int from)
{
    uint32_t m = 0;
    for (int i = 0; i < 32 && from + i < emu_pins(e); i++)                 /* PADS_BANK0 GPIOx: PUE bit 3, PDE bit 2 */
        if ((e->gpio.pads[from + i] >> (up ? 3 : 2)) & 1) m |= 1u << i;
    return m;
}

int emu_console_read(emu_t *e, char *buf, int max)
{
    int n = 0;
    while (n < max && e->con_rd != e->con_wr) buf[n++] = (char)e->con_ring[e->con_rd++ % sizeof e->con_ring];
    return n;
}

void emu_console_write(emu_t *e, int ch)
{
    if (e->avr) { atmega_type(e, (uint8_t)ch); return; }
    uint8_t b = (uint8_t)ch;
    if (usb_cdc_ready(e)) usb_host_send(e, b); else uart_rx_push(e, 0, b);
}

int emu_breakpoints(emu_t *e, const int *lines, int count, int *places)
{
    if (!e->debug) return 0;
    debug_clear(e->debug);
    for (int i = 0; i < count; i++) places[i] = debug_break(e->debug, lines[i]);
    return 1;
}

int emu_step(emu_t *e, int how) { if (!e->debug) return 0; debug_go(e->debug, how); return 1; }
int emu_held(emu_t *e) { return e->held; }
int emu_debug_state(emu_t *e, int frame, char *json, int max) { return e->debug ? debug_state(e->debug, frame, json, max) : 0; }

int emu_stopped(emu_t *e, char *reason, int max)
{
    if (!e->stop) return 0;
    if (reason && max > 0) snprintf(reason, (size_t)max, "%s", e->stop_reason);
    return 1;
}
