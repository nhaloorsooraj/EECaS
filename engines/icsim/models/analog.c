/* analog.c - op-amps, comparators and the 555. */
#include "../include/icsim.h"
#include <math.h>

/* ---------------- op-amps ----------------------------------------------------- */
#define OPEN_GAIN 1e5
#define EXACT     2e-3                        /* V + the same part of the voltage: allowed error of a step */

typedef struct { double bandwidth, slew, from_top, from_bottom, ohms; uint8_t amp[4][3]; int amps; } opamp_t;      /* Hz, V/s, V to the supplies; pins: out, minus, plus */
typedef struct { double x, x1, rate; } amp_t;

/* The output runs towards gain * (plus - minus) as fast as bandwidth and slew rate allow. slope: change by the input. */
static double amp_next(ic_t *ic, ic_solve_t *s, const opamp_t *t, int k, double *slope)
{
    const amp_t *a = (amp_t *)ic_state(ic) + k;
    double top = ic_volts(ic, ic_pin(ic, "V+")) - t->from_top, bottom = ic_volts(ic, ic_pin(ic, "V-")) + t->from_bottom;
    *slope = 0;
    if (top <= bottom) return ic_volts(ic, ic_pin(ic, "V-"));
    if (ics_settling(s)) return fmin(top, fmax(bottom, a->x));
    double dt = ics_dt(s), w = 6.283185307179586 * t->bandwidth, part = dt * w / (1 + dt * w / OPEN_GAIN);
    double middle = (top + bottom) / 2, in = ics_volts(ic, s, t->amp[k][2]) - ics_volts(ic, s, t->amp[k][1]);
    double x = a->x + part * (in - (a->x - middle) / OPEN_GAIN), most = t->slew * dt;
    if (x > a->x + most) x = a->x + most;
    else if (x < a->x - most) x = a->x - most;
    else *slope = part;
    if (x >= top || x <= bottom) { *slope = 0; return x >= top ? top : bottom; }
    return x;
}
static void opamp_load(ic_t *ic, ic_solve_t *s)
{
    const opamp_t *t = ic_model(ic)->data;
    for (int k = 0; k < t->amps; k++) {
        const uint8_t *p = t->amp[k];
        double slope, x = amp_next(ic, s, t, k, &slope), g = 1 / t->ohms;
        ics_conductance(ic, s, p[0], -1, g);
        ics_transfer(ic, s, -1, p[0], p[2], p[1], g * slope);
        ics_current(ic, s, -1, p[0], g * (x - slope * (ics_volts(ic, s, p[2]) - ics_volts(ic, s, p[1]))));
    }
}
static double opamp_error(ic_t *ic, ic_solve_t *s)
{
    const opamp_t *t = ic_model(ic)->data;
    double worst = 0, slope;
    for (int k = 0; k < t->amps; k++) {
        amp_t *a = (amp_t *)ic_state(ic) + k;
        a->x1 = amp_next(ic, s, t, k, &slope);
        if (ics_settling(s)) continue;
        worst = fmax(worst, fabs((a->x1 - a->x) - a->rate * ics_dt(s)) / 2 / (EXACT * (1 + fabs(a->x1))));
    }
    return worst;
}
static void opamp_step(ic_t *ic, double share, double dt)
{
    const opamp_t *t = ic_model(ic)->data;
    for (int k = 0; k < t->amps; k++) {
        amp_t *a = (amp_t *)ic_state(ic) + k;
        a->rate = dt > 0 ? (a->x1 - a->x) / dt : 0;
        a->x += (a->x1 - a->x) * share;
    }
}
#define DUAL_PINS "1OUT> 1IN-= 1IN+= V-- 2IN+= 2IN-= 2OUT> V++"
#define OPAMP(ID, NAME, TITLE, PINS, ...) \
    static const opamp_t ID##_table = { __VA_ARGS__ }; \
    static const ic_model_t ID = { .name = NAME, .title = TITLE, .group = "Analog", .pins = PINS, .data = &ID##_table, .state_size = 4 * sizeof(amp_t), \
        .load = opamp_load, .error = opamp_error, .on_step = opamp_step, .nonlinear = true }
OPAMP(lm358, "LM358", "2 op-amps, output down to 0 V", DUAL_PINS, 1e6, 0.5e6, 1.5, 0.005, 50, { { 0, 1, 2 }, { 6, 5, 4 } }, 2);
OPAMP(lm324, "LM324", "4 op-amps, output down to 0 V", "1OUT> 1IN-= 1IN+= V++ 2IN+= 2IN-= 2OUT> 3OUT> 3IN-= 3IN+= V-- 4IN+= 4IN-= 4OUT>", 1e6, 0.5e6, 1.5, 0.005, 50,
    { { 0, 1, 2 }, { 6, 5, 4 }, { 7, 8, 9 }, { 13, 12, 11 } }, 4);
OPAMP(tl072, "TL072", "2 fast op-amps", DUAL_PINS, 3e6, 13e6, 1.5, 1.5, 125, { { 0, 1, 2 }, { 6, 5, 4 } }, 2);
OPAMP(mcp6002, "MCP6002", "2 op-amps, rail to rail", DUAL_PINS, 1e6, 0.6e6, 0.025, 0.025, 100, { { 0, 1, 2 }, { 6, 5, 4 } }, 2);
OPAMP(lm741, "LM741", "Op-amp", "NULL1. IN-= IN+= V-- NULL2. OUT> V++ NC.", 1e6, 0.5e6, 1, 1.5, 75, { { 5, 1, 2 } }, 1);

/* ---------------- comparators with open collector -------------------------------- */
typedef struct { uint8_t pin[4][3]; int count; } comparator_t;      /* out, minus, plus */
static void comparator_build(ic_t *ic)
{
    const comparator_t *t = ic_model(ic)->data;
    for (int k = 0; k < t->count; k++) ic_watch(ic, k, t->pin[k][2], t->pin[k][1], 1, 0, 1e-3);
}
static void comparator_threshold(ic_t *ic, int id, int above)
{
    const comparator_t *t = ic_model(ic)->data;
    int out = t->pin[id][0];
    if (above) ic_release(ic, out, IC_US(1.3));
    else ic_drive_from(ic, out, ic_pin(ic, "GND"), 0.05, 40, IC_US(1.3));
}
static void comparator_start(ic_t *ic)
{
    const comparator_t *t = ic_model(ic)->data;
    for (int k = 0; k < t->count; k++) comparator_threshold(ic, k, ic_volts(ic, t->pin[k][2]) > ic_volts(ic, t->pin[k][1]));
}
static const comparator_t lm393_table = { { { 0, 1, 2 }, { 6, 5, 4 } }, 2 }, lm339_table = { { { 1, 3, 4 }, { 0, 5, 6 }, { 13, 7, 8 }, { 12, 9, 10 } }, 4 };
#define COMPARATOR(NAME, TITLE, PINS, TABLE) { .name = NAME, .title = TITLE, .group = "Analog", .pins = PINS, .data = &TABLE, .build = comparator_build, .start = comparator_start, .on_threshold = comparator_threshold }
static const ic_model_t lm393 = COMPARATOR("LM393", "2 comparators, need a pull-up", "1OUT> 1IN-= 1IN+= GND- 2IN+= 2IN-= 2OUT> VCC+", lm393_table);
static const ic_model_t lm339 = COMPARATOR("LM339", "4 comparators, need a pull-up", "2OUT> 1OUT> VCC+ 1IN-= 1IN+= 2IN-= 2IN+= 3IN-= 3IN+= 4IN-= 4IN+= GND- 4OUT> 3OUT>", lm339_table);

/* ---------------- 555 --------------------------------------------------------------- */
enum { GND, TRIG, OUT, RESET, CONT, THRES, DISCH, VCC };
enum { OVER, ABOVE_TRIGGER, NOT_RESET };
typedef struct { bool on, over, under, reset; } ne555_t;
typedef struct { double from_top, top_ohms, from_bottom, bottom_ohms, discharge; } timer_t;

static void ne555_build(ic_t *ic)
{
    ic_inside(ic, "R", "ohms=5k", (int[]){ VCC, CONT });
    ic_inside(ic, "R", "ohms=10k", (int[]){ CONT, GND });
    ic_inside(ic, "R", "ohms=100k", (int[]){ VCC, RESET });      /* left open, it does not reset */
    ic_watch(ic, OVER, THRES, CONT, 1, 0, 1e-3);
    ic_watch(ic, ABOVE_TRIGGER, TRIG, CONT, 0.5, 0, 1e-3);
    ic_watch(ic, NOT_RESET, RESET, GND, 1, 0.7, 0.1);
}
static void ne555_show(ic_t *ic)
{
    IC_STATE(ne555_t, t);
    const timer_t *k = ic_model(ic)->data;
    if (t->reset) t->on = false;
    else if (t->under) t->on = true;
    else if (t->over) t->on = false;
    if (t->on) { ic_drive_from(ic, OUT, VCC, -k->from_top, k->top_ohms, IC_NS(100)); ic_release(ic, DISCH, IC_NS(100)); }
    else { ic_drive_from(ic, OUT, GND, k->from_bottom, k->bottom_ohms, IC_NS(100)); ic_drive_from(ic, DISCH, GND, 0, k->discharge, IC_NS(100)); }
}
static void ne555_start(ic_t *ic)
{
    IC_STATE(ne555_t, t);
    double ground = ic_volts(ic, GND), control = ic_volts(ic, CONT) - ground;
    *t = (ne555_t){ false, ic_volts(ic, THRES) - ground > control, ic_volts(ic, TRIG) - ground < control / 2, ic_volts(ic, RESET) - ground < 0.7 };
    ne555_show(ic);
}
static void ne555_threshold(ic_t *ic, int id, int above)
{
    IC_STATE(ne555_t, t);
    if (id == OVER) t->over = above;
    else if (id == ABOVE_TRIGGER) t->under = !above;
    else t->reset = !above;
    ne555_show(ic);
}
static const timer_t bipolar = { 1.3, 8, 0.05, 10, 8 }, cmos = { 0, 60, 0, 12, 12 };
#define TIMER(NAME, TITLE, TABLE) { .name = NAME, .title = TITLE, .group = "Analog", .pins = "GND- TRIG= OUT> /RESET= CONT= THRES= DISCH> VCC+", .state_size = sizeof(ne555_t), .data = &TABLE, \
    .build = ne555_build, .start = ne555_start, .on_threshold = ne555_threshold }
static const ic_model_t ne555 = TIMER("NE555", "Timer", bipolar), tlc555 = TIMER("TLC555", "Timer, CMOS, from 2 V", cmos);

const ic_model_t *const analog_models[] = { &ne555, &tlc555, &lm358, &lm324, &tl072, &mcp6002, &lm741, &lm393, &lm339, NULL };
