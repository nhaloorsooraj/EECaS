/* test.c - checks the models against truth tables and formulas. Run by build.bat. Prints what failed and the result. */
#include "../include/icsim.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

static int failed, passed;
static icsim_t *sim;
static char problem[200];

static void check(const char *what, bool ok)
{
    if (ok) { passed++; return; }
    failed++;
    printf("FAIL  %s\n", what);
}
static void near(const char *what, double value, double want, double percent)
{
    char text[200];
    snprintf(text, sizeof text, "%s: %g, not %g", what, value, want);
    check(text, fabs(value - want) <= fabs(want) * percent / 100);
}
static void circuit(const char *text)
{
    icsim_free(sim);
    sim = icsim_read(text, problem, sizeof problem);
    icsim_ready(sim, NULL, 0);
    if (problem[0]) check(problem, false);
}
static ic_time now;
static void run(double us) { now += IC_US(us); icsim_run(sim, now); }
static void start(const char *text) { now = 0; circuit(text); }
static double volts(const char *net) { return icsim_volts(sim, icsim_net(sim, net)); }
static bool high(const char *net) { return volts(net) > 2.5; }
static void set(const char *port, double v) { icsim_port(icsim_part(sim, port), v, 25); }
static void put(const char *port, int level) { set(port, level ? 5 : 0); }
static void pulse(const char *port) { put(port, 1); run(1); put(port, 0); run(1); }

/* A part with every pin on a net of its name, and a port of that name at each input. */
static void bench(const char *model)
{
    char text[4000] = "fix 5V 5\nfix 0V 0\n", nets[600] = "";
    const ic_model_t *m = icsim_find(model);
    if (!m) { check(model, false); return; }
    char pins[400];
    snprintf(pins, sizeof pins, "%s", m->pins);
    for (char *p = strtok(pins, " "); p; p = strtok(NULL, " ")) {
        size_t n = strlen(p) - 1;
        char mark = n && strchr(">*=+-.", p[n]) ? p[n] : 0;
        if (mark) p[n] = 0;
        size_t at = strlen(nets);
        snprintf(nets + at, sizeof nets - at, "%s%s", at ? "," : "", mark == '+' ? "5V" : mark == '-' ? "0V" : mark == '.' ? "-" : p);
        at = strlen(text);
        if (!mark || mark == '*' || mark == '=') snprintf(text + at, sizeof text - at, "part %s PORT - %s\n", p, p);
    }
    size_t at = strlen(text);
    snprintf(text + at, sizeof text - at, "part U %s - %s\n", model, nets);
    start(text);
}
static void inputs(const char *names, unsigned v)      /* the first one is bit 0 */
{
    char list[200];
    snprintf(list, sizeof list, "%s", names);
    for (char *p = strtok(list, " "); p; p = strtok(NULL, " "), v >>= 1) put(p, v & 1);
}
static unsigned outputs(const char *names)
{
    char list[200];
    unsigned v = 0;
    snprintf(list, sizeof list, "%s", names);
    int i = 0;
    for (char *p = strtok(list, " "); p; p = strtok(NULL, " ")) v |= (unsigned)high(p) << i++;
    return v;
}

static double frequency(const char *net, double settle_us, double us, double *duty)
{
    run(settle_us);
    icsim_run(sim, now);
    double first = 0, last = 0, up = 0, whole = 0, step = us / 20000;
    int n = 0;
    bool was = high(net);
    for (int i = 0; i < 20000; i++) {
        run(step);
        bool is = high(net);
        if (is && !was) { if (!n++) first = (double)now; last = (double)now; whole = up; }
        if (n && is) up += step;
        was = is;
    }
    if (duty) *duty = whole * 1e6 / (last - first);
    return n > 1 ? (n - 1) / ((last - first) * 1e-12) : 0;
}

/* ---------------- logic -------------------------------------------------------- */
static void gate(const char *model, const char *in, const char *out, int n, unsigned truth)
{
    bench(model);
    for (unsigned v = 0; v < 1u << n; v++) {
        char what[60];
        inputs(in, v);
        run(1);
        snprintf(what, sizeof what, "%s inputs %u", model, v);
        check(what, high(out) == (truth >> v & 1));
    }
}
static void logic(void)
{
    const char *const quads[][2] = { { "1A 1B", "1Y" }, { "2A 2B", "2Y" }, { "3A 3B", "3Y" }, { "4A 4B", "4Y" } };
    for (int k = 0; k < 4; k++) {
        gate("74HC00", quads[k][0], quads[k][1], 2, 7); gate("74HC02", quads[k][0], quads[k][1], 2, 1);
        gate("74HC08", quads[k][0], quads[k][1], 2, 8); gate("74HC32", quads[k][0], quads[k][1], 2, 14); gate("74HC86", quads[k][0], quads[k][1], 2, 6);
    }
    const char *const hex[][2] = { { "1A", "1Y" }, { "2A", "2Y" }, { "3A", "3Y" }, { "4A", "4Y" }, { "5A", "5Y" }, { "6A", "6Y" } };
    for (int k = 0; k < 6; k++) { gate("74HC04", hex[k][0], hex[k][1], 1, 1); gate("74HC14", hex[k][0], hex[k][1], 1, 1); }
    const char *const triple[][2] = { { "1A 1B 1C", "1Y" }, { "2A 2B 2C", "2Y" }, { "3A 3B 3C", "3Y" } };
    for (int k = 0; k < 3; k++) { gate("74HC10", triple[k][0], triple[k][1], 3, 0x7f); gate("74HC11", triple[k][0], triple[k][1], 3, 0x80); gate("74HC27", triple[k][0], triple[k][1], 3, 1); }
    const char *const dual[][2] = { { "1A 1B 1C 1D", "1Y" }, { "2A 2B 2C 2D", "2Y" } };
    for (int k = 0; k < 2; k++) { gate("74HC20", dual[k][0], dual[k][1], 4, 0x7fff); gate("74HC21", dual[k][0], dual[k][1], 4, 0x8000); }
    bench("74HC30");
    inputs("A B C D E F G H", 255); run(1); check("74HC30 all high", !high("Y"));
    inputs("A B C D E F G H", 127); run(1); check("74HC30 one low", high("Y"));

    /* The delay is the one of the table, and a pulse that is shorter gets lost. */
    bench("74HC00");
    inputs("1A 1B", 1); run(1); check("74HC00 high before", high("1Y"));
    put("1B", 1); icsim_run(sim, now += IC_NS(8)); check("74HC00 has not switched after 8 ns", high("1Y"));
    icsim_run(sim, now += IC_NS(2)); check("74HC00 has switched after 10 ns", !high("1Y"));
    put("1B", 0); icsim_run(sim, now += IC_NS(5)); put("1B", 1);
    bool stayed = true;
    for (int i = 0; i < 30; i++) { icsim_run(sim, now += IC_NS(1)); stayed &= !high("1Y"); }
    check("a pulse of 5 ns is lost", stayed);

    bench("74HC125");
    put("/1OE", 0); put("1A", 1); run(1); check("74HC125 passes", high("1Y"));
    put("/1OE", 1); run(1); check("74HC125 lets go", isnan(volts("1Y")));
    bench("74HC244");
    inputs("/1OE /2OE", 0); inputs("1A1 1A2 1A3 1A4 2A1 2A2 2A3 2A4", 0xa5); run(1);
    check("74HC244", outputs("1Y1 1Y2 1Y3 1Y4 2Y1 2Y2 2Y3 2Y4") == 0xa5);
    bench("74HC541");
    inputs("/OE1 /OE2", 0); inputs("A1 A2 A3 A4 A5 A6 A7 A8", 0x35); run(1);
    check("74HC541", outputs("Y1 Y2 Y3 Y4 Y5 Y6 Y7 Y8") == 0x35);
    bench("74HC245");
    put("/OE", 0); put("DIR", 1); inputs("A1 A2 A3 A4 A5 A6 A7 A8", 0x5c); run(1);
    check("74HC245 from A to B", outputs("B1 B2 B3 B4 B5 B6 B7 B8") == 0x5c);

    bench("74HC138"); inputs("/E1 /E2 E3", 4);
    for (unsigned v = 0; v < 8; v++) { inputs("A0 A1 A2", v); run(1); check("74HC138", outputs("/Y0 /Y1 /Y2 /Y3 /Y4 /Y5 /Y6 /Y7") == (0xff & ~(1u << v))); }
    bench("74HC238"); inputs("/E1 /E2 E3", 4); inputs("A0 A1 A2", 6); run(1); check("74HC238", outputs("Y0 Y1 Y2 Y3 Y4 Y5 Y6 Y7") == 64);
    bench("74HC139"); inputs("/1E /2E", 0); inputs("1A0 1A1 2A0 2A1", 2 | 1 << 2); run(1);
    check("74HC139", outputs("/1Y0 /1Y1 /1Y2 /1Y3 /2Y0 /2Y1 /2Y2 /2Y3") == (0xff & ~(4u | 0x20u)));
    bench("74HC151"); put("/E", 0); inputs("I0 I1 I2 I3 I4 I5 I6 I7", 0x92);
    for (unsigned v = 0; v < 8; v++) { inputs("S0 S1 S2", v); run(1); check("74HC151", high("Y") == (0x92 >> v & 1) && high("/Y") != high("Y")); }
    bench("74HC157"); put("/E", 0); inputs("1I0 2I0 3I0 4I0", 5); inputs("1I1 2I1 3I1 4I1", 12); put("S", 0); run(1);
    check("74HC157 takes 0", outputs("1Y 2Y 3Y 4Y") == 5);
    put("S", 1); run(1); check("74HC157 takes 1", outputs("1Y 2Y 3Y 4Y") == 12);

    bench("74HC74"); inputs("/1CLR /1PRE /2CLR /2PRE", 15); put("1D", 1); run(1); pulse("1CLK");
    check("74HC74 takes D", high("1Q") && !high("/1Q"));
    put("1D", 0); run(1); check("74HC74 keeps it", high("1Q"));
    put("/1CLR", 0); run(1); check("74HC74 clears", !high("1Q") && high("/1Q"));
    const char *const octals[] = { "74HC273", "74HC373", "74HC374", "74HC573", "74HC574" };
    for (int k = 0; k < 5; k++) {
        const char *clock = k == 1 || k == 3 ? "LE" : "CLK", *q = "Q0 Q1 Q2 Q3 Q4 Q5 Q6 Q7", *d = "D0 D1 D2 D3 D4 D5 D6 D7";
        bench(octals[k]);
        put(k ? "/OE" : "/CLR", !k); put(clock, 0); inputs(d, 0x4b); run(1); pulse(clock); inputs(d, 0xff); run(1);
        check(octals[k], outputs(q) == 0x4b);
        put(k ? "/OE" : "/CLR", !!k); run(1);
        check("and lets go or clears", k ? isnan(volts("Q0")) : outputs(q) == 0);
    }
    bench("74HC595"); inputs("/SRCLR /OE SRCLK RCLK", 1);
    for (int i = 7; i >= 0; i--) { put("SER", 0xc5 >> i & 1); run(1); pulse("SRCLK"); }
    check("74HC595 waits for the latch", outputs("QA QB QC QD QE QF QG QH") == 0);
    pulse("RCLK"); check("74HC595", outputs("QA QB QC QD QE QF QG QH") == 0xc5 && high("QH'"));
    bench("74HC165"); inputs("SH//LD CLKINH CLK", 0); inputs("A B C D E F G H", 0x9a); run(1); put("SH//LD", 1); run(1);
    unsigned got = 0;
    for (int i = 0; i < 8; i++) { got = got << 1 | high("QH"); pulse("CLK"); }
    check("74HC165", got == 0x9a);
    bench("74HC164"); inputs("/CLR B CLK", 3);
    for (int i = 7; i >= 0; i--) { put("A", 0x67 >> i & 1); run(1); pulse("CLK"); }
    check("74HC164", outputs("QA QB QC QD QE QF QG QH") == 0x67);
    bench("74HC163"); inputs("/CLR /LOAD ENP ENT CLK", 15); inputs("A B C D", 0); run(1);
    for (unsigned i = 1; i < 18; i++) { pulse("CLK"); check("74HC163", outputs("QA QB QC QD") == (i & 15) && high("RCO") == ((i & 15) == 15)); }
    bench("74HC4017"); inputs("CLK CLKINH RST", 0); run(1);
    for (unsigned i = 1; i < 12; i++) { pulse("CLK"); check("74HC4017", outputs("Q0 Q1 Q2 Q3 Q4 Q5 Q6 Q7 Q8 Q9") == 1u << i % 10); }
    bench("74HC4040"); inputs("CLK CLR", 0); run(1);
    for (int i = 0; i < 1000; i++) pulse("CLK");
    check("74HC4040", outputs("Q0 Q1 Q2 Q3 Q4 Q5 Q6 Q7 Q8 Q9 Q10 Q11") == 1000);

    start("fix V 5\nfix G 0\npart U 74HC04 - A,A,-,-,-,-,G,-,-,-,-,-,-,V\n"); run(1);
    check("a loop does not hang", true);
    run(2000); check("and is switched off", *icsim_note(icsim_part(sim, "U")) != 0);
    /* RC oscillator: thresholds 0.45 V around the middle */
    start("fix V 5\nfix G 0\npart U 74HC14 - A,Y,-,-,-,-,G,-,-,-,-,-,-,V\npart R R ohms=10k A,Y\npart C C capacitance=10n A,G\n");
    near("74HC14 oscillator", frequency("Y", 1000, 5000, NULL), 1 / (2 * 1.004e-4 * log(2.95 / 2.05)), 1);
}

/* ---------------- analog ---------------------------------------------------------- */
static void analog(void)
{
    start("fix V 5\nfix G 0\npart R1 R ohms=1k V,M\npart R2 R ohms=3k M,G\n"); run(1);
    near("divider", volts("M"), 3.75, 0.001);
    start("fix V 5\nfix G 0\npart P PORT - A\npart R R ohms=10k A,M\npart C C capacitance=1u M,G\n"); put("P", 0); run(100); put("P", 1);
    run(5000); near("RC after half a time constant", volts("M"), 5 * (1 - exp(-5e-3 / 10.025e-3)), 0.3);
    run(5025); near("RC after one", volts("M"), 5 * (1 - exp(-1)), 0.3);
    run(90000); near("RC in the end", volts("M"), 5, 0.1);
    start("fix G 0\npart P PORT - A\npart L L inductance=10m A,M\npart R R ohms=75 M,G\n"); set("P", 0); run(10); set("P", 5);
    run(100); near("RL after one time constant", volts("M"), 3.75 * (1 - exp(-1)), 0.5);
    /* ringing: 1 mH and 1 uF at 5.03 kHz */
    start("fix G 0\npart P PORT - A\npart L L inductance=1m A,M\npart C C capacitance=1u M,G\n"); set("P", 0); run(10); set("P", 5);
    run(99.3); check("LC rings over", volts("M") > 5.1 && volts("M") < 10);

    start("fix V 5\nfix G 0\npart R R ohms=330 V,A\npart D LED - A,G\n"); run(10);
    near("LED at 9 mA", volts("A"), 2.0, 1);
    start("fix V 5\nfix G 0\npart R R ohms=430 V,A\npart D D - A,G\n"); run(10); near("diode at 10 mA", volts("A"), 0.7, 1);
    start("fix V 12\nfix G 0\npart R R ohms=690 V,A\npart D ZENER zener=5.1 G,A\n"); run(10); near("Zener at 10 mA", volts("A"), 5.1, 1);
    start("fix V 5\nfix G 0\npart P PORT - I\npart RB R ohms=10k I,B\npart RC R ohms=1k V,C\npart Q NPN - B,C,G\n"); put("P", 1); run(10);
    check("NPN closes", volts("C") < 0.2);
    put("P", 0); run(10); near("NPN opens", volts("C"), 5, 0.1);
    start("fix V 5\nfix G 0\npart I R ohms=430k V,B\npart RC R ohms=1k V,C\npart Q NPN gain=200 B,C,G\n"); run(10);
    near("NPN gain", 5 - volts("C"), 2.0, 2);
    start("fix V 5\nfix G 0\npart P PORT - B\npart RC R ohms=1k G,C\npart Q PNP - X,C,V\npart RB R ohms=10k B,X\n"); put("P", 0); run(10);
    check("PNP closes", volts("C") > 4.8);
    start("fix V 12\nfix G 0\npart P PORT - I\npart RL R ohms=12 V,D\npart Q NMOS - I,D,G\n"); put("P", 1); run(10);
    near("NMOS on", volts("D"), 12 * 0.0417 / 12.04, 5);
    put("P", 0); run(10); near("NMOS off", volts("D"), 12, 0.1);
    start("fix V 5\nfix G 0\npart P PORT - I\npart RL R ohms=50 G,D\npart Q PMOS - I,D,V\n"); put("P", 0); run(10); check("PMOS on", volts("D") > 4.9);
    put("P", 1); run(10); check("PMOS off", volts("D") < 0.1);
    start("fix G 0\npart S SINE amplitude=10 A,G\npart D D - A,M\npart R R ohms=10k M,G\npart C C capacitance=10u M,G\n"); run(60000);
    check("rectifier", volts("M") > 8.5 && volts("M") < 9);

    /* op-amps */
    start("fix V 9\nfix G 0\npart P PORT - I\npart U LM358 - O,N,I,G,-,-,-,V\npart R1 R ohms=1k N,G\npart R2 R ohms=9k O,N\n"); set("P", 0.3); run(1000);
    near("LM358 amplifies by 10", volts("O"), 3, 0.2);
    set("P", 2); run(1000); near("LM358 stops below the supply", volts("O"), 7.5, 1);
    start("fix V 5\nfix G 0\npart P PORT - I\npart U MCP6002 - O,O,I,G,-,-,-,V\n"); set("P", 0.5); run(100); set("P", 4.5); run(3);
    near("MCP6002 slew rate", volts("O"), 0.5 + 0.6 * 3, 6);
    run(100); near("MCP6002 follows", volts("O"), 4.5, 0.1);
    start("fix V 12\nfix G 0\npart B1 R ohms=100 V,H\npart B2 R ohms=100 H,G\npart U LM358 - O,N,H,G,-,-,-,V\npart S SINE frequency=1k;amplitude=1 I,H\npart R1 R ohms=10k I,N\npart R2 R ohms=20k O,N\n");
    double low = 99, top = 0;
    run(5000);
    for (int i = 0; i < 1000; i++) { run(2); low = fmin(low, volts("O")); top = fmax(top, volts("O")); }
    near("inverting amplifier", (top - low) / 2, 2, 3);
    start("fix V 5\nfix G 0\npart P PORT - I\npart RP R ohms=10k V,O\npart R1 R ohms=10k V,T\npart R2 R ohms=10k T,G\npart U LM393 - O,T,I,G,-,-,-,V\n");
    set("P", 2.4); run(10); check("LM393 low", volts("O") < 0.2);
    set("P", 2.6); run(10); near("LM393 high", volts("O"), 5, 0.1);

    /* 555: 1.44 / ((R1 + 2 R2) C) */
    double duty, f, r1 = 10e3, r2 = 47e3, c = 100e-9;
    start("fix V 5\nfix G 0\npart U TLC555 - G,T,O,V,N,T,D,V\npart R1 R ohms=10k V,D\npart R2 R ohms=47k D,T\npart C C capacitance=100n T,G\npart CN C capacitance=10n N,G\n");
    f = frequency("O", 20000, 100000, &duty);
    near("555 frequency", f, 1 / (log(2) * (r1 + 2 * r2) * c), 1); near("555 duty cycle", duty, (r1 + r2) / (r1 + 2 * r2), 1.5);
    start("fix V 5\nfix G 0\npart U NE555 - G,T,O,-,-,T,D,V\npart R1 R ohms=10k V,D\npart R2 R ohms=47k D,T\npart C C capacitance=100n T,G\n");
    near("NE555 frequency, reset open", frequency("O", 20000, 100000, NULL), 1 / (log(2) * (r1 + 2 * r2) * c), 1);
    start("fix V 5\nfix G 0\npart P PORT - I\npart U NE555 - G,I,O,V,-,M,M,V\npart R R ohms=100k V,M\npart C C capacitance=1u M,G\n");
    put("P", 1); run(1000); check("555 waits", !high("O"));
    put("P", 0); run(10); put("P", 1); run(109000); check("555 one pulse is on at 109 ms", high("O"));
    run(1800); check("and over at 111 ms", !high("O"));
    start("fix G 0\npart B BATTERY volts=9 V,G\npart U NE555 - G,T,O,V,N,T,D,V\npart R1 R ohms=10k V,D\npart R2 R ohms=10k D,T\npart C C capacitance=10n T,G\n");
    near("555 on a battery", frequency("O", 1000, 5000, NULL), 1 / (log(2) * 30e3 * 10e-9), 1);
}

/* ---------------- drivers ------------------------------------------------------------ */
static void drivers(void)
{
    const char *bridge = "fix V 5\nfix B 12\nfix G 0\npart A PORT - IN1\npart K PORT - IN2\npart E PORT - EN\npart U L298 - G,O1,O2,B,IN1,EN,IN2,G,V,G,G,G,-,-,G\npart M MOTOR volts=10;rpm=300;ohms=20 O1,O2\n";
    start(bridge); put("A", 1); put("K", 0); put("E", 1); run(600000);
    ic_t *m = icsim_part(sim, "M");
    double full = icsim_value(m, "rpm");
    check("L298 turns the motor", full > 300 && full < 380);
    put("A", 0); put("K", 1); run(1200000); near("and back", icsim_value(m, "rpm"), -full, 1);
    put("K", 0); run(600000); check("and brakes", fabs(icsim_value(m, "rpm")) < 3);
    for (int i = 0; i < 1500; i++) { put("A", 1); run(500); put("A", 0); run(500); }
    near("PWM at half", icsim_value(m, "rpm"), full / 2, 5);
    start("fix V 5\nfix B 9\nfix G 0\npart A PORT - I1\npart U L293D - V,I1,O1,G,G,O2,G,B,G,G,-,G,G,-,G,V\npart R R ohms=100 O1,O2\n"); put("A", 1); run(10);
    near("L293D", volts("O1") - volts("O2"), 9 * 100 / 104.3, 1);
    start("fix B 12\nfix G 0\npart A PORT - I\npart U ULN2003 - I,-,-,-,-,-,-,G,B,-,-,-,-,-,-,O\npart R R ohms=120 B,O\npart L L inductance=10m O,X\npart X R ohms=240 X,B\n"); set("A", 3.3); run(1000);
    check("ULN2003 switches at 3.3 V", volts("O") < 1);
    double peak = 0;
    set("A", 0);
    for (int i = 0; i < 100; i++) { run(0.5); peak = fmax(peak, volts("O")); }
    check("and its diode holds the coil", peak > 12.2 && peak < 14);
}

/* ---------------- buses ---------------------------------------------------------------- */
static void line(const char *port, int level) { icsim_port(icsim_part(sim, port), level ? NAN : 0, 25); run(2); }
static void begin(void) { line("D", 1); line("K", 1); line("D", 0); line("K", 0); }
static void end(void) { line("D", 0); line("K", 1); line("D", 1); }
static bool send(int b)
{
    for (int i = 7; i >= 0; i--) { line("D", b >> i & 1); line("K", 1); line("K", 0); }
    line("D", 1); line("K", 1);
    bool ok = !high("SDA");
    line("K", 0);
    return ok;
}
static int receive(bool more)
{
    int b = 0;
    line("D", 1);
    for (int i = 0; i < 8; i++) { line("K", 1); b = b << 1 | high("SDA"); line("K", 0); }
    line("D", !more); line("K", 1); line("K", 0); line("D", 1);
    return b;
}
static int adc(int channel)
{
    put("CS", 0); run(1);
    int out = 0, command = 1 << 16 | 1 << 15 | channel << 12;      /* 17 clocks: start, single, channel, then the answer */
    for (int i = 16; i >= 0; i--) { put("DI", command >> i & 1); run(1); put("CK", 1); run(1); out = out << 1 | high("DO"); put("CK", 0); run(1); }
    put("CS", 1); run(1);
    return out & 1023;
}
static void buses(void)
{
#define BUS "fix V 5\nfix G 0\npart D PORT - SDA\npart K PORT - SCL\npart R1 R ohms=4k7 V,SDA\npart R2 R ohms=4k7 V,SCL\n"
    start(BUS "part U 24C32 - V,G,G,G,SDA,SCL,G,V\npart X PCF8574 - G,G,G,P0,-,-,-,G,-,-,-,P7,INT,SCL,SDA,V\npart P PORT - P7\npart R3 R ohms=10k V,INT\npart T DS3231 temperature=-3.25 -,V,-,-,-,-,-,-,-,-,-,-,G,-,SDA,SCL\n");
    line("K", 1); line("D", 1);
    begin(); check("nobody answers at 0x22", !send(0x44)); end();
    begin(); check("24C32 answers", send(0xa2)); send(0x01); send(0x1f); send(0x5a); send(0xc3); end();
    begin(); send(0xa2); send(0x01); send(0x1f); begin(); check("24C32 answers to read", send(0xa3));
    check("24C32 keeps bytes", receive(true) == 0x5a && receive(false) == 0xff); end();
    begin(); send(0xa2); send(0x01); send(0x00); begin(); send(0xa3); check("24C32 stays in its page", receive(false) == 0xc3); end();

    begin(); check("PCF8574 answers", send(0x40)); send(0xfe); end();
    check("PCF8574 sets pins", !high("P0") && high("INT"));
    put("P", 0); run(10); check("PCF8574 tells of a change", !high("INT"));
    begin(); send(0x41); check("PCF8574 reads pins", receive(false) == 0x7e); end();
    check("and is quiet again", high("INT"));

    begin(); send(0xd0); const int set_to[] = { 0, 0x58, 0x59, 0x23, 2, 0x28, 0x02, 0x24 };      /* 28 February 2024, 23:59:58 */
    for (int i = 0; i < 8; i++) check("DS3231 takes the time", send(set_to[i]));
    end(); run(3000000);
    begin(); send(0xd0); send(0); begin(); send(0xd1);
    const int want[] = { 0x01, 0, 0, 3, 0x29, 0x02, 0x24 };
    for (int i = 0; i < 7; i++) check("DS3231 knows leap years", receive(i < 6) == want[i]);
    end();
    begin(); send(0xd0); send(0x11); begin(); send(0xd1); int whole = receive(true), part = receive(false); end();
    near("DS3231 temperature", (signed char)whole + (part >> 6) * 0.25, -3.25, 0);

    start("fix V 5\nfix G 0\npart CS PORT - CS\npart DI PORT - DI\npart CK PORT - CK\npart A R ohms=1k V,M\npart B R ohms=3k M,G\npart U MCP3008 - G,G,M,G,G,G,G,V,G,CS,DI,DO,CK,G,V,V\n");
    put("CS", 1); put("CK", 0); run(1);
    near("MCP3008 reads 3.75 V", adc(2), 768, 0.2);
    check("MCP3008 full scale", adc(7) == 1023);
    check("MCP3008 zero", adc(0) == 0);
}

/* ---------------- changes while it runs --------------------------------------------------- */
static void editing(void)
{
    const char *one = "fix V 5\nfix G 0\npart R R ohms=10k V,M\npart C C capacitance=1u M,G\npart U 74HC163 - V,-,G,G,G,G,V,G,V,V,-,-,-,-,-,V\n";
    start(one); run(10000);
    double before = volts("M");
    icsim_t *next = icsim_read("fix V 5\nfix G 0\npart N R ohms=1M Q,G\npart R R ohms=10k V,M\npart C C capacitance=1u M,G\n", problem, sizeof problem);
    icsim_ready(next, sim, now);
    icsim_free(sim);
    sim = next;
    near("a capacitor keeps its charge when the circuit is edited", volts("M"), before, 0.1);
    run(10000); near("and goes on", volts("M"), 5 * (1 - exp(-2)), 0.3);
    start("fix G 0\npart P PORT - A\npart U 74HC04 - G,Y,-,-,-,-,G,-,-,-,-,-,-,A\n"); set("P", 0); run(1); check("no supply, no output", isnan(volts("Y")));
    set("P", 3.3); run(1); near("the output follows the supply", volts("Y"), 3.3, 1);
    start("fix V 5\nfix G 0\npart U 74HC04 - V,Y,G,Y,-,-,G,-,-,-,-,-,-,V\n"); run(1); check("two outputs against each other", icsim_shorted(sim, icsim_net(sim, "Y")));
}

/* Signal generator, pattern generator, counter. */
static double part_value(const char *part, const char *what) { return icsim_value(icsim_part(sim, part), what); }
static void instruments(void)
{
    static const struct { const char *wave; double quarter, eighth; } WAVES[] = { { "sine", 3, 2.4142 }, { "triangle", 3, 2 }, { "square", 3, 3 }, { "sawtooth", 0, -0.5 } };
    char text[400];
    for (int i = 0; i < 4; i++) {
        snprintf(text, sizeof text, "fix 0V 0\npart G GENERATOR wave=%s;frequency=1k;amplitude=2;offset=1 OUT,0V\npart R R ohms=1M OUT,0V\n", WAVES[i].wave);
        start(text);
        run(5125); near(WAVES[i].wave, volts("OUT"), WAVES[i].eighth, 1);
        run(125); if (i < 3) near(WAVES[i].wave, volts("OUT"), WAVES[i].quarter, 1);
    }
    start("fix 0V 0\npart G GENERATOR wave=triangle;frequency=2345 OUT,0V\npart C COUNTER level=0.2;gate=10m OUT,0V,0V\n");
    run(100000);
    near("counter: frequency", part_value("C", "hertz"), 2345, 0.1); near("counter: pulses", part_value("C", "count"), 234, 1);
    start("fix 0V 0\npart P PATTERN pattern=01A5FF00;rate=1k;repeat=no;high=3.3 D0,D1,D2,D3,D4,D5,D6,D7,0V\n");
    static const int WANT[] = { 0x01, 0xa5, 0xff, 0, 0 };
    run(500);
    for (int i = 0; i < 5; i++, run(1000)) {
        int got = 0;
        for (int k = 0; k < 8; k++) { char net[4] = { 'D', (char)('0' + k), 0 }; got |= (volts(net) > 1.6) << k; }
        near("pattern", got + 1, WANT[i] + 1, 0);
    }
}

/* Three controllers on one bus, each with its own SPI. */
static char side;
static void line_of(const char *name, int level) { char port[8]; snprintf(port, sizeof port, "%s%c", name, side); put(port, level); }
static int spi(const char *hex)             /* returns the last byte */
{
    int got = 0;
    char out[4] = { 'S', 'O', side, 0 };
    line_of("CS", 0); run(0.2);
    for (unsigned b; sscanf(hex, "%2x", &b) == 1; hex += 2) {
        got = 0;
        for (int i = 7; i >= 0; i--) { line_of("SI", b >> i & 1); run(0.1); got = got << 1 | high(out); line_of("CK", 1); run(0.1); line_of("CK", 0); run(0.1); }
    }
    line_of("CS", 1); run(0.2);
    return got;
}
/* Bluetooth modules: a phone, AT commands, and two modules on one channel. */
static char heard[600];
static void serial_send(const char *net, const char *text, double bit) { for (; *text; text++) { put(net, 0); run(bit); for (int i = 0; i < 8; i++) { put(net, *text >> i & 1); run(bit); } put(net, 1); run(bit); } }
static const char *serial_get(const char *net, double bit, double us)
{
    int n = 0;
    for (double t = 0; t < us;) {
        if (high(net)) { run(bit / 8); t += bit / 8; continue; }
        int b = 0;
        run(bit * 1.4);
        for (int i = 0; i < 8; i++) { b |= high(net) << i; run(bit); }
        t += bit * 9.4;
        heard[n++] = (char)b;
    }
    heard[n] = 0;
    return heard;
}
static void bluetooth(void)
{
    char said[64];
    start("fix V 5\nfix G 0\npart E PORT - E\npart R PORT - R\npart B HC-05 talks_to=phone;baud=9600 E,V,G,T,R,S\n");
    put("E", 0); put("R", 1); run(1000);
    double bit = 1e6 / 9600;
    check("HC-05: connected to the phone", high("S"));
    serial_send("R", "Hi 42\n", bit); run(500);
    int n = icsim_talk(icsim_part(sim, "B"), said, sizeof said);
    check("HC-05: the phone gets the text", n == 6 && !memcmp(said, "Hi 42\n", 6));
    icsim_hear(icsim_part(sim, "B"), "on!", 3);
    check("HC-05: and answers", !strcmp(serial_get("T", bit, 5000), "on!"));
    put("E", 1); run(100);
    serial_send("R", "AT\n", bit); check("HC-05: AT", !strcmp(serial_get("T", bit, 6000), "OK\r\n") && !high("S"));
    serial_send("R", "AT+NAME=Robot\n", bit); serial_get("T", bit, 6000);
    serial_send("R", "AT+NAME?\n", bit); check("HC-05: its name", !strcmp(serial_get("T", bit, 30000), "+NAME:Robot\r\nOK\r\n"));
    serial_send("R", "AT+UART=38400,0,0\n", bit); serial_get("T", bit, 6000);
    put("E", 0); run(100); bit = 1e6 / 38400;
    serial_send("R", "fast", bit); run(500);
    check("HC-05: another speed", icsim_talk(icsim_part(sim, "B"), said, sizeof said) == 4 && !memcmp(said, "fast", 4));
    start("fix V 5\nfix G 0\npart R PORT - R\npart B HC-05 talks_to=nobody G,V,G,T,R,S\n");
    put("R", 1); run(5000);
    serial_send("R", "x", 1e6 / 9600); run(500);
    check("HC-05: with nobody there", !high("S") && icsim_talk(icsim_part(sim, "B"), said, sizeof said) == 0);
}

/* The reader, asked the way its libraries do it. */
static int rc(int reg, int value) { char hex[20]; snprintf(hex, sizeof hex, "%02X%02X", value < 0 ? 0x80 | reg << 1 : reg << 1, value < 0 ? 0 : value); return spi(hex); }
static int ask_card(const char *hex, int bits, uint8_t *answer)          /* -1: nobody answers */
{
    rc(1, 0); rc(4, 0x7f); rc(10, 0x80);
    for (unsigned b; sscanf(hex, "%2x", &b) == 1; hex += 2) rc(9, (int)b);
    rc(13, bits); rc(1, 12); rc(13, 0x80 | bits);
    for (int i = 0; i < 40 && !(rc(4, -1) & 0x31); i++) run(1000);
    if (!(rc(4, -1) & 0x30)) return -1;
    int n = rc(10, -1);
    for (int i = 0; i < n; i++) answer[i] = (uint8_t)rc(9, -1);
    return n;
}
static bool key(const char *hex)
{
    rc(1, 0); rc(4, 0x7f); rc(10, 0x80);
    for (unsigned b; sscanf(hex, "%2x", &b) == 1; hex += 2) rc(9, (int)b);
    rc(1, 14);
    for (int i = 0; i < 40 && !(rc(4, -1) & 0x11); i++) run(1000);
    return rc(8, -1) & 8;
}
static void rfid(void)
{
    uint8_t a[64];
    side = 'A';
    start("fix V 5\nfix G 0\npart CSA PORT - CSA\npart CKA PORT - CKA\npart SIA PORT - SIA\npart U RC522 card=on_the_reader;uid=DEADBEEF CSA,CKA,SIA,SOA,I,G,V,V\n");
    line_of("CS", 1); line_of("CK", 0); line_of("SI", 0); run(100);
    near("RC522: version", rc(0x37, -1), 0x92, 0);
    rc(0x2a, 0x80); rc(0x2b, 0xa9); rc(0x2c, 3); rc(0x2d, 0xe8); rc(0x15, 0x40); rc(0x11, 0x3d);
    check("RC522: no field, no card", ask_card("26", 7, a) < 0);
    rc(0x14, 0x83);
    rc(1, 0); rc(5, 4); rc(10, 0x80); rc(9, 0x50); rc(9, 0); rc(1, 3);
    check("RC522: CRC", (rc(5, -1) & 4) && rc(0x22, -1) == 0x57 && rc(0x21, -1) == 0xcd);
    check("RC522: a card is there", ask_card("26", 7, a) == 2 && a[0] == 4 && a[1] == 0);
    check("RC522: its number", ask_card("9320", 0, a) == 5 && a[0] == 0xde && a[3] == 0xef && a[4] == (0xde ^ 0xad ^ 0xbe ^ 0xef));
    rc(0x12, 0x80);                           /* the chip adds the CRC itself */
    check("RC522: selected", ask_card("9370DEADBEEF22", 0, a) == 3 && a[0] == 8);
    check("RC522: reading needs a key", ask_card("3004", 0, a) == 1 && a[0] == 4 && (rc(12, -1) & 7) == 4);
    check("RC522: the right key", key("6004FFFFFFFFFFFFDEADBEEF"));
    check("RC522: writing", ask_card("A004", 0, a) == 1 && a[0] == 10 && ask_card("00112233445566778899AABBCCDDEEFF", 0, a) == 1 && a[0] == 10);
    check("RC522: reading", ask_card("3004", 0, a) == 18 && a[0] == 0 && a[15] == 0xff);
    check("RC522: another sector needs its own key", ask_card("3008", 0, a) == 1 && a[0] == 4);
    ask_card("5000", 0, a); rc(8, 0); rc(0x12, 0);
    check("RC522: a card at rest does not answer, unless it is woken", ask_card("26", 7, a) < 0 && ask_card("52", 7, a) == 2);
    rc(0x12, 0x80); ask_card("9320", 0, a); ask_card("9370DEADBEEF22", 0, a);
    check("RC522: a wrong key", !key("6004000000000000DEADBEEF"));
}

static void can(void)
{
    char text[3000] = "fix 5V 5\nfix 0V 0\npart RA R ohms=120 H,L\npart RB R ohms=120 H,L\n";
    for (char c = 'A'; c <= 'C'; c++) {
        size_t n = strlen(text);
        snprintf(text + n, sizeof text - n, "part M%c MCP2515 crystal=16M T%c,R%c,-,-,-,-,-,-,0V,-,-,INT%c,CK%c,SI%c,SO%c,CS%c,5V,5V\npart D%c MCP2551 - T%c,0V,5V,R%c,-,L,H,0V\n"
            "part CK%c PORT - CK%c\npart SI%c PORT - SI%c\npart CS%c PORT - CS%c\n", c, c, c, c, c, c, c, c, c, c, c, c, c, c, c, c, c);
    }
    start(text);
    for (side = 'A'; side <= 'C'; side++) { line_of("CS", 1); line_of("CK", 0); }
    run(10);
    near("CAN: recessive", volts("H") - volts("L") + 1, 1, 1);
    for (side = 'A'; side <= 'C'; side++) {
        near("CAN: configuration mode", spi("030E00"), 0x80, 0);
        spi("022A00"); spi("0229F0"); spi("022886");          /* 500 kbit/s */
        spi("026064"); spi("027060"); spi("022B03"); spi("020F00");
    }
    run(50);
    side = 'A';
    near("CAN: normal mode", spi("030E00") + 1, 1, 0);
    spi("40246000000811223344556677FF"); spi("81"); run(300);        /* identifier 0x123 */
    near("CAN: sent", spi("032C00") & 4, 4, 0);
    side = 'B';
    check("CAN: interrupt", !high("INTB"));
    near("CAN: identifier", spi("036100"), 0x24, 0); near("CAN: identifier", spi("036200"), 0x60, 0);
    near("CAN: length", spi("036500"), 8, 0); near("CAN: last byte", spi("036D00"), 0xff, 0);
    near("CAN: first byte", spi("9200"), 0x11, 0);
    check("CAN: reading clears the interrupt", high("INTB") && !(spi("032C00") & 1));
    /* A and C at the same time: the lower identifier first, the other one after it */
    side = 'C'; spi("90"); spi("402000000001CC"); side = 'A'; spi("400000000001AA"); side = 'B'; spi("9200"); spi("050C0000");
    side = 'A'; put("CSC", 0); run(0.2);
    for (int i = 7; i >= 0; i--) { put("SIC", 0x81 >> i & 1); put("SIA", 0x81 >> i & 1); if (i == 7) put("CSA", 0); run(0.2); put("CKC", 1); put("CKA", 1); run(0.2); put("CKC", 0); put("CKA", 0); run(0.2); }
    put("CSC", 1); put("CSA", 1); run(500);
    side = 'B';
    near("CAN: the lower identifier wins", spi("9200"), 0xaa, 0); near("CAN: the other one follows", spi("9600"), 0xcc, 0);
    /* a wrong filter, an extended identifier, and nobody who answers */
    side = 'C'; spi("020F80"); side = 'B'; spi("020F80"); run(10);
    spi("026000"); spi("027000"); spi("0220FFE3FFFF"); spi("0224FFE3FFFF"); spi("0200123B4567"); spi("020F00"); run(50);
    side = 'A'; spi("40123B456702BEEF"); spi("81"); run(400);
    side = 'B';
    near("CAN: extended identifier", spi("036400"), 0x67, 0); near("CAN: extended identifier", spi("9200"), 0xbe, 0);
    side = 'A'; spi("40123B456602BEEF"); spi("81"); run(400);
    side = 'B';
    near("CAN: the filter", spi("032C00") + 1, 1, 0);
    spi("020F80"); side = 'A'; spi("81"); run(8000);
    near("CAN: nobody answers", spi("031C00"), 128, 0); check("CAN: it tries again", spi("033000") & 8);
    side = 'B'; spi("020F00"); run(1000); side = 'A';
    check("CAN: until someone does", !(spi("033000") & 8));
    /* loopback */
    spi("020F80"); spi("020F40"); run(50); spi("026060"); spi("052CFF00"); spi("402000000001DD"); spi("81"); run(400);
    check("CAN: loopback", (spi("032C00") & 5) == 5 && spi("9200") == 0xdd);
}

int main(void)
{
    logic(); analog(); drivers(); buses(); instruments(); can(); bluetooth(); rfid(); editing();
    static char json[1 << 17];
    const ic_model_t *const *list;
    check("the list fits", icsim_describe(json, sizeof json) > 0);
    printf("%d models. %s: %d checks", icsim_models(&list), failed ? "NOT PASSED" : "ALL PASSED", passed + failed);
    printf(failed ? ", %d failed\n" : "\n", failed);
    return failed != 0;
}
