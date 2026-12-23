/* passive.c - resistor, capacitor, inductor, diodes, transistors, sources, motor, and the port to the world outside. */
#include "../include/icsim.h"
#include <math.h>

/* === CONTROL KNOBS === */
#define THETA     0.55                        /* of the integration: 0.5 is exact but rings, 1 damps too much */
#define EXACT_V   2e-3                        /* V + the same part of the voltage: allowed error of a step */
#define EXACT_A   1e-4
#define HEAT      0.02585                     /* V, kT/q at 27 degrees */

/* ---------------- resistors ------------------------------------------------- */
static double at_least(double v, double least) { return v > least ? v : least; }

static void r_load(ic_t *ic, ic_solve_t *s) { ics_conductance(ic, s, 0, 1, 1 / at_least(ic_param(ic, "ohms"), 1e-3)); }
static const ic_model_t resistor = { .name = "R", .title = "Resistor", .group = "Passive", .pins = "1= 2=", .params = "ohms=1k:ohm", .load = r_load };

static void pot_load(ic_t *ic, ic_solve_t *s)
{
    double ohms = ic_param(ic, "ohms"), at = fmin(1, fmax(0, ic_param(ic, "position") / 100));
    ics_conductance(ic, s, 0, 1, 1 / at_least(ohms * at, 1));
    ics_conductance(ic, s, 1, 2, 1 / at_least(ohms * (1 - at), 1));
}
static const ic_model_t potentiometer = { .name = "POT", .title = "Potentiometer", .group = "Passive", .pins = "1= W= 2=", .params = "ohms=10k:ohm position=50:%", .load = pot_load };

/* ---------------- capacitor and inductor ------------------------------------- */
typedef struct { double v, i, v1, i1; } store_t;

static void store_step(ic_t *ic, double share, double dt)
{
    IC_STATE(store_t, m);
    (void)dt;
    m->v += (m->v1 - m->v) * share;
    m->i += (m->i1 - m->i) * share;
}

static double c_companion(ic_t *ic, ic_solve_t *s, double *amps)
{
    IC_STATE(store_t, m);
    double c = at_least(ic_param(ic, "capacitance"), 1e-15), theta = ics_settling(s) ? 1 : THETA, g = c / (theta * ics_dt(s));
    *amps = g * m->v + (1 - theta) / theta * m->i;
    return g;
}
static void c_load(ic_t *ic, ic_solve_t *s)
{
    double amps, g = c_companion(ic, s, &amps);
    ics_conductance(ic, s, 0, 1, g);
    ics_current(ic, s, 1, 0, amps);
}
static double c_error(ic_t *ic, ic_solve_t *s)
{
    IC_STATE(store_t, m);
    double amps, g = c_companion(ic, s, &amps);
    m->v1 = ics_volts(ic, s, 0) - ics_volts(ic, s, 1);
    m->i1 = g * m->v1 - amps;
    return ics_dt(s) * fabs(m->i1 - m->i) / (2 * at_least(ic_param(ic, "capacitance"), 1e-15)) / (EXACT_V * (1 + fabs(m->v1)));
}
static const ic_model_t capacitor = { .name = "C", .title = "Capacitor", .group = "Passive", .pins = "1= 2=", .params = "capacitance=100n:F", .state_size = sizeof(store_t),
    .load = c_load, .error = c_error, .on_step = store_step };

static double l_companion(ic_t *ic, ic_solve_t *s, double *amps)
{
    IC_STATE(store_t, m);
    double l = at_least(ic_param(ic, "inductance"), 1e-12), theta = ics_settling(s) ? 1 : THETA, g = theta * ics_dt(s) / l;
    *amps = m->i + (1 - theta) * ics_dt(s) / l * m->v;
    return g;
}
static void l_load(ic_t *ic, ic_solve_t *s)
{
    double amps, g = l_companion(ic, s, &amps);
    ics_conductance(ic, s, 0, 1, g);
    ics_current(ic, s, 0, 1, amps);
}
static double l_error(ic_t *ic, ic_solve_t *s)
{
    IC_STATE(store_t, m);
    double amps, g = l_companion(ic, s, &amps);
    m->v1 = ics_volts(ic, s, 0) - ics_volts(ic, s, 1);
    m->i1 = g * m->v1 + amps;
    return ics_dt(s) * fabs(m->v1 - m->v) / (2 * at_least(ic_param(ic, "inductance"), 1e-12)) / (EXACT_A + 2e-3 * fabs(m->i1));
}
static double l_value(ic_t *ic, const char *what) { IC_STATE(store_t, m); return what[0] == 'a' ? m->i : NAN; }
static const ic_model_t inductor = { .name = "L", .title = "Inductor", .group = "Passive", .pins = "1= 2=", .params = "inductance=1m:H", .state_size = sizeof(store_t),
    .load = l_load, .error = l_error, .on_step = store_step, .value = l_value };

/* ---------------- junctions -------------------------------------------------- */
/* Newton's method overshoots on an exponential: lets the voltage rise only as far as the current is sensible. */
static double hold_back(ic_solve_t *s, double v, double *last, double heat, double is)
{
    double critical = heat * log(heat / (1.414 * is)), old = *last;
    if (v > critical && fabs(v - old) > 2 * heat) {
        if (old > 0) { double a = 1 + (v - old) / heat; v = a > 0 ? old + heat * log(a) : critical; }
        else v = heat * log(v / heat);
        ics_limited(s);
    }
    return *last = v;
}

/* A diode between two pins. Returns its current at the held back voltage. */
typedef struct { double v; } junction_t;
static double junction(ic_t *ic, ic_solve_t *s, junction_t *j, int from, int to, double sign, double is, double heat, double *g, double *at)
{
    double v = hold_back(s, sign * (ics_volts(ic, s, from) - ics_volts(ic, s, to)), &j->v, heat, is), e = exp(fmin(v / heat, 200));
    *g = is / heat * e + 1e-12;
    *at = v;
    return is * (e - 1) + 1e-12 * v;
}

typedef struct { junction_t forward; double amps; } diode_t;
static void d_load(ic_t *ic, ic_solve_t *s)
{
    IC_STATE(diode_t, d);
    double heat = ic_param(ic, "ideality") * HEAT, g, v, i;
    i = junction(ic, s, &d->forward, 0, 1, 1, 0.01 * exp(-ic_param(ic, "drop") / heat), heat, &g, &v);
    d->amps = i;
    ics_conductance(ic, s, 0, 1, g);
    ics_current(ic, s, 0, 1, i - g * v);
}
static double d_value(ic_t *ic, const char *what) { IC_STATE(diode_t, d); return what[0] == 'a' ? d->amps : NAN; }
#define DIODE(NAME, TITLE, PARAMS) { .name = NAME, .title = TITLE, .group = "Passive", .pins = "A= K=", .params = PARAMS, .state_size = sizeof(diode_t), .load = d_load, .nonlinear = true, .value = d_value }
static const ic_model_t diode = DIODE("D", "Diode", "drop=0.7:V ideality=1.8"), schottky = DIODE("SCHOTTKY", "Schottky diode", "drop=0.25:V ideality=1.05"), led = DIODE("LED", "LED", "drop=2:V ideality=2.2");

/* Breaks through at `zener` volts backwards. */
typedef struct { junction_t forward, back; } zener_t;
static void z_load(ic_t *ic, ic_solve_t *s)
{
    IC_STATE(zener_t, z);
    double g, v, i = junction(ic, s, &z->forward, 0, 1, 1, 0.01 * exp(-0.7 / (1.8 * HEAT)), 1.8 * HEAT, &g, &v);
    ics_conductance(ic, s, 0, 1, g);
    ics_current(ic, s, 0, 1, i - g * v);
    double soft = 0.04, over = ics_volts(ic, s, 1) - ics_volts(ic, s, 0) - ic_param(ic, "zener"), held = hold_back(s, over + 0.7, &z->back.v, soft, 0.01 * exp(-0.7 / soft)), e = exp((held - 0.7) / soft);
    g = 0.01 / soft * e; i = 0.01 * e;
    ics_conductance(ic, s, 1, 0, g);
    ics_current(ic, s, 1, 0, i - g * (held - 0.7 + ic_param(ic, "zener")));
}
static const ic_model_t zener = { .name = "ZENER", .title = "Zener diode", .group = "Passive", .pins = "A= K=", .params = "zener=5.1:V", .state_size = sizeof(zener_t), .load = z_load, .nonlinear = true };

/* ---------------- transistors ------------------------------------------------- */
enum { B, C, E };
typedef struct { junction_t be, bc; } bjt_t;
static void bjt_load(ic_t *ic, ic_solve_t *s)      /* Ebers and Moll */
{
    IC_STATE(bjt_t, t);
    double sign = *(const double *)ic_model(ic)->data, gain = at_least(ic_param(ic, "gain"), 1), back = 2, is = 1e-14;
    double ge, gc, ve, vc, ie = junction(ic, s, &t->be, B, E, sign, is, HEAT, &ge, &ve), icc = junction(ic, s, &t->bc, B, C, sign, is, HEAT, &gc, &vc);
    ics_conductance(ic, s, B, E, ge / gain);
    ics_current(ic, s, B, E, sign * (ie - ge * ve) / gain);
    ics_conductance(ic, s, B, C, gc / back);
    ics_current(ic, s, B, C, sign * (icc - gc * vc) / back);
    ics_transfer(ic, s, C, E, B, E, ge);
    ics_transfer(ic, s, C, E, B, C, -gc);
    ics_current(ic, s, C, E, sign * ((ie - ge * ve) - (icc - gc * vc)));
}
static const double PLUS = 1, MINUS = -1;
#define BJT(NAME, TITLE, SIGN) { .name = NAME, .title = TITLE, .group = "Transistors", .pins = "B= C= E=", .params = "gain=200", .state_size = sizeof(bjt_t), .data = &SIGN, .load = bjt_load, .nonlinear = true }
static const ic_model_t npn = BJT("NPN", "NPN transistor", PLUS), pnp = BJT("PNP", "PNP transistor", MINUS);

enum { G, D, S };
typedef struct { junction_t body; } mos_t;
static void mos_load(ic_t *ic, ic_solve_t *s)      /* Shichman and Hodges, with the body diode */
{
    IC_STATE(mos_t, t);
    double sign = *(const double *)ic_model(ic)->data, vth = ic_param(ic, "threshold"), drive = 4.5 - vth;
    double k = 1 / (at_least(ic_param(ic, "ohms"), 1e-4) * at_least(drive, 0.5));      /* `ohms` at 4.5 V on the gate */
    double vds = sign * (ics_volts(ic, s, D) - ics_volts(ic, s, S));
    int d = D, src = S;
    if (vds < 0) { d = S; src = D; vds = -vds; }
    double vov = sign * (ics_volts(ic, s, G) - ics_volts(ic, s, src)) - vth, i = 0, gm = 0, gds = 1e-12;
    if (vov > 0 && vds < vov) { i = k * (vov - vds / 2) * vds; gm = k * vds; gds += k * (vov - vds); }
    else if (vov > 0) { i = k / 2 * vov * vov; gm = k * vov; gds += 1e-3 * i; }
    ics_conductance(ic, s, d, src, gds);
    ics_transfer(ic, s, d, src, G, src, gm);
    ics_current(ic, s, d, src, sign * (i - gm * (vov + vth) - gds * vds));
    double g, v, body = junction(ic, s, &t->body, S, D, sign, 1e-12, HEAT * 1.2, &g, &v);
    ics_conductance(ic, s, S, D, g);
    ics_current(ic, s, S, D, sign * (body - g * v));
}
#define MOS(NAME, TITLE, SIGN) { .name = NAME, .title = TITLE, .group = "Transistors", .pins = "G= D= S=", .params = "threshold=2:V ohms=0.05:ohm", .state_size = sizeof(mos_t), .data = &SIGN, .load = mos_load, .nonlinear = true }
static const ic_model_t nmos = MOS("NMOS", "N-channel MOSFET", PLUS), pmos = MOS("PMOS", "P-channel MOSFET", MINUS);

/* ---------------- sources ------------------------------------------------------ */
static void v_load(ic_t *ic, ic_solve_t *s)
{
    double g = 1 / at_least(ic_param(ic, "ohms"), 1e-3);
    ics_conductance(ic, s, 0, 1, g);
    ics_current(ic, s, 1, 0, g * ic_param(ic, "volts"));
}
static const ic_model_t battery = { .name = "BATTERY", .title = "Battery or supply", .group = "Sources", .pins = "+= -=", .params = "volts=5:V ohms=0.1:ohm", .load = v_load };

static double wave(ic_t *ic, double t) { return ic_param(ic, "offset") + ic_param(ic, "amplitude") * sin(6.283185307179586 * ic_param(ic, "frequency") * t); }
static void sine_load(ic_t *ic, ic_solve_t *s)
{
    ics_conductance(ic, s, 0, 1, 0.02);
    ics_current(ic, s, 1, 0, 0.02 * wave(ic, ics_time(ic, s)));
}
static double sine_error(ic_t *ic, ic_solve_t *s)      /* a step is a straight line: keeps it close to the curve */
{
    double w = 6.283185307179586 * ic_param(ic, "frequency") * ics_dt(s), a = fabs(ic_param(ic, "amplitude"));
    return fmin(w * w / 8, 2) * a / (EXACT_V * (1 + a));
}
static void sine_step(ic_t *ic, double share, double dt) { (void)ic; (void)share; (void)dt; }
static const ic_model_t sine = { .name = "SINE", .title = "Sine generator, 50 ohm", .group = "Sources", .pins = "+= -=", .params = "frequency=1k:Hz amplitude=1:V offset=0:V", .load = sine_load, .error = sine_error, .on_step = sine_step };

static void square(ic_t *ic, int id)
{
    double period = 1 / at_least(ic_param(ic, "frequency"), 1e-3), duty = fmin(1, fmax(0, ic_param(ic, "duty") / 100));
    (void)id;
    bool *high = ic_state(ic);
    *high = !*high;
    double lasts = period * (*high ? duty : 1 - duty);
    if (lasts > 0) ic_drive_from(ic, 0, 1, *high ? ic_param(ic, "high") : 0, 50, 0);
    ic_timer(ic, 0, (ic_time)(lasts * 1e12));
}
static void square_start(ic_t *ic) { square(ic, 0); }
static const ic_model_t clock_source = { .name = "CLOCK", .title = "Square wave generator, 50 ohm", .group = "Sources", .pins = "+> -=", .params = "frequency=1k:Hz high=5:V duty=50:%", .state_size = sizeof(bool),
    .start = square_start, .on_timer = square };

/* ---------------- motor ---------------------------------------------------------- */
#define MOTOR_FRICTION 0.05                 /* part of the torque of a blocked motor, at full speed */
#define MOTOR_LAG     5e-4                    /* s, inductance over resistance */
#define MOTOR_SPIN_UP 0.08                    /* s, to two thirds of the speed */
typedef struct { double i, w, i1, w1, rate, turns; } motor_t;
static double motor_k(ic_t *ic) { return ic_param(ic, "volts") / (1 + MOTOR_FRICTION) / at_least(ic_param(ic, "rpm") / 60 * 6.283185307179586, 0.1); }
static void motor_load(ic_t *ic, ic_solve_t *s)
{
    IC_STATE(motor_t, m);
    double r = at_least(ic_param(ic, "ohms"), 0.01), l = r * MOTOR_LAG / ics_dt(s), g = 1 / (r + l);
    ics_conductance(ic, s, 0, 1, g);
    ics_current(ic, s, 0, 1, g * (l * m->i - motor_k(ic) * m->w));
}
static double motor_error(ic_t *ic, ic_solve_t *s)
{
    IC_STATE(motor_t, m);
    double r = at_least(ic_param(ic, "ohms"), 0.01), dt = ics_dt(s), l = r * MOTOR_LAG / dt, k = motor_k(ic), full = ic_param(ic, "volts") / r;
    m->i1 = (ics_volts(ic, s, 0) - ics_volts(ic, s, 1) - k * m->w + l * m->i) / (r + l);
    m->w1 = ics_settling(s) ? m->w : m->w + dt / MOTOR_SPIN_UP * (m->i1 * r / k - MOTOR_FRICTION * m->w);
    double rate = (m->i1 - m->i) / dt, error = dt * fabs(rate - m->rate) / 2 / (0.01 * full);
    m->rate = ics_settling(s) ? 0 : rate;
    return fmax(error, fabs(m->w1 - m->w) * k / ic_param(ic, "volts") / 0.05);
}
static void motor_step(ic_t *ic, double share, double dt)
{
    IC_STATE(motor_t, m);
    double before = m->w;
    m->i += (m->i1 - m->i) * share;
    m->w += (m->w1 - m->w) * share;
    m->turns += (before + m->w) / 2 * dt * share / 6.283185307179586;
}
static double motor_value(ic_t *ic, const char *what)
{
    IC_STATE(motor_t, m);
    return what[0] == 'r' ? m->w * 60 / 6.283185307179586 : what[0] == 't' ? m->turns : what[0] == 'a' ? m->i : NAN;
}
static const ic_model_t motor = { .name = "MOTOR", .title = "DC motor", .group = "Loads", .pins = "+= -=", .params = "volts=6:V rpm=200:rpm ohms=10:ohm", .state_size = sizeof(motor_t),
    .load = motor_load, .error = motor_error, .on_step = motor_step, .value = motor_value };

/* ---------------- the world outside ------------------------------------------------ */
static void pull_load(ic_t *ic, ic_solve_t *s)
{
    double g = 1 / at_least(ic_param(ic, "ohms"), 1);
    ics_conductance(ic, s, 0, -1, g);
    ics_current(ic, s, -1, 0, g * ic_param(ic, "volts"));
}
static const ic_model_t pull = { .name = "PULL", .title = "", .group = "", .pins = "P=", .params = "volts=3.3 ohms=4k7", .load = pull_load };
static const ic_model_t port = { .name = "PORT", .title = "", .group = "", .pins = "P*" };

const ic_model_t *const passive_models[] = { &port, &pull, &resistor, &potentiometer, &capacitor, &inductor, &diode, &schottky, &zener, &led, &npn, &pnp, &nmos, &pmos, &battery, &sine, &clock_source, &motor, NULL };
