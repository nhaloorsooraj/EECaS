/* instruments.c - generators and a counter. */
#include "../include/icsim.h"
#include <math.h>
#include <string.h>

/* === CONTROL KNOBS === */
#define OUTPUT_OHMS 50.0
#define EXACT_V     1e-3                      /* how close the steps keep to the curve, V and share */
#define EDGE        0.005                     /* of a period: the time in which square and sawtooth jump */

/* ---------------- signal generator ------------------------------------------------ */
static double shape(ic_t *ic, double at)      /* at: periods. -1 to 1 */
{
    const char *w = ic_text(ic, "wave");
    double p = at - floor(at), duty = fmin(0.99, fmax(0.01, ic_param(ic, "duty") / 100));
    if (w[0] == 's' && w[1] == 'i') return sin(6.283185307179586 * p);
    if (w[0] == 't') return p < 0.25 ? 4 * p : p < 0.75 ? 2 - 4 * p : 4 * p - 4;
    if (w[0] == 's' && w[1] == 'a') return p < 1 - EDGE ? 2 * p / (1 - EDGE) - 1 : 1 - 2 * (p - 1 + EDGE) / EDGE;
    return p < EDGE ? 2 * p / EDGE - 1 : p < duty ? 1 : p < duty + EDGE ? 1 - 2 * (p - duty) / EDGE : -1;
}
static double signal(ic_t *ic, double t) { return ic_param(ic, "offset") + ic_param(ic, "amplitude") * shape(ic, t * ic_param(ic, "frequency")); }
static void signal_load(ic_t *ic, ic_solve_t *s)
{
    ics_conductance(ic, s, 0, 1, 1 / OUTPUT_OHMS);
    ics_current(ic, s, 1, 0, signal(ic, ics_time(ic, s)) / OUTPUT_OHMS);
}
/* A step is a straight line. It is too long if the curve leaves that line, looked at in four places, so that no edge hides in it. */
static double signal_error(ic_t *ic, ic_solve_t *s)
{
    double dt = ics_dt(s), t = ics_time(ic, s), a = signal(ic, t - dt), b = signal(ic, t), most = 0;
    if (dt * ic_param(ic, "frequency") > 0.05) return 4;
    for (int i = 1; i < 5; i++) most = fmax(most, fabs(signal(ic, t - dt + dt * i / 5) - a - (b - a) * i / 5));
    return most / (EXACT_V * (1 + 3 * fabs(ic_param(ic, "amplitude"))));
}
static void signal_step(ic_t *ic, double share, double dt) { (void)ic; (void)share; (void)dt; }
static const ic_model_t generator = { .name = "GENERATOR", .title = "Signal generator, 50 ohm", .group = "Instruments", .pins = "+= -=",
    .params = "frequency=1k:Hz wave=sine:sine|square|triangle|sawtooth amplitude=1:V offset=0:V duty=50:%", .load = signal_load, .error = signal_error, .on_step = signal_step };

/* ---------------- pattern generator ------------------------------------------------ */
typedef struct { int at; bool ended; } pattern_t;
static int digit(char c) { return c >= '0' && c <= '9' ? c - '0' : (c | 32) >= 'a' && (c | 32) <= 'f' ? (c | 32) - 'a' + 10 : -1; }
static void pattern_next(ic_t *ic, int id)
{
    IC_STATE(pattern_t, p);
    const char *text = ic_text(ic, "pattern");
    int steps = (int)strlen(text) / 2, value = 0;
    if (!steps) return;
    if (p->at >= steps) {
        if (ic_text(ic, "repeat")[0] == 'n') return;
        p->at = 0;
    }
    for (int k = 0; k < 2; k++) {
        int d = digit(text[2 * p->at + k]);
        if (d < 0) { ic_note(ic, "pattern: two of 0-9 and A-F for each step"); return; }
        value = value << 4 | d;
    }
    for (int k = 0; k < 8; k++) ic_drive_from(ic, k, 8, value >> k & 1 ? ic_param(ic, "high") : 0, OUTPUT_OHMS, 0);
    p->at++;
    ic_timer(ic, id, (ic_time)(1e12 / fmax(1e-3, ic_param(ic, "rate"))));
}
static void pattern_start(ic_t *ic) { ((pattern_t *)ic_state(ic))->at = 0; pattern_next(ic, 0); }
static const ic_model_t pattern = { .name = "PATTERN", .title = "Pattern generator, 8 lines", .group = "Instruments", .pins = "D0> D1> D2> D3> D4> D5> D6> D7> GND=",
    .params = "rate=1k:Hz pattern=0102040810204080 high=5:V repeat=yes:yes|no", .state_size = sizeof(pattern_t), .start = pattern_start, .on_timer = pattern_next };

/* ---------------- counter ------------------------------------------------------------ */
typedef struct { double count, seen, hertz; ic_time first, last; } counter_t;      /* first and last rise since the last display */
enum { COUNT_IN, COUNT_RESET };
static void counter_build(ic_t *ic)
{
    ic_watch(ic, COUNT_IN, 0, 2, 1, ic_param(ic, "level"), 0.2);
    ic_watch(ic, COUNT_RESET, 1, 2, 1, ic_param(ic, "level"), 0.2);
}
static void counter_edge(ic_t *ic, int id, int above)
{
    IC_STATE(counter_t, c);
    if (!above) return;
    if (id == COUNT_RESET) { memset(c, 0, sizeof *c); return; }
    c->count++;
    c->last = ic_now(ic);
    if (!c->seen++ && !c->first) c->first = c->last;
}
/* From rise to rise, not pulses in a time: so it is exact for slow signals too. */
static void counter_show(ic_t *ic, int id)
{
    IC_STATE(counter_t, c);
    if (c->last > c->first && c->seen) { c->hertz = c->seen / ((double)(c->last - c->first) / 1e12); c->first = c->last; c->seen = 0; }
    else if (c->first && (double)(ic_now(ic) - c->last) / 1e12 * c->hertz > 3) c->hertz = 0;
    ic_timer(ic, id, (ic_time)(fmax(1e-3, ic_param(ic, "gate")) * 1e12));
}
static void counter_start(ic_t *ic) { counter_show(ic, 0); }
static double counter_value(ic_t *ic, const char *what) { IC_STATE(counter_t, c); return !strcmp(what, "count") ? c->count : !strcmp(what, "hertz") ? c->hertz : NAN; }
static const ic_model_t counter = { .name = "COUNTER", .title = "Counter and frequency meter", .group = "Instruments", .pins = "IN= RESET= GND=",
    .params = "level=1.4:V gate=100m:s", .state_size = sizeof(counter_t), .build = counter_build, .start = counter_start, .on_threshold = counter_edge, .on_timer = counter_show, .value = counter_value };

const ic_model_t *const instrument_models[] = { &generator, &pattern, &counter, NULL };
