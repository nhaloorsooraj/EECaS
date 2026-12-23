/*
 * logic.c - the 74HC family. Pins are numbered from 0 here, so pin 1 of the package is 0.
 * Delays are typical values at 4.5 to 5 V. Chips that only combine inputs are one line in a table.
 */
#include "../include/icsim.h"

#define CHIP(NAME, TITLE, PINS) .name = NAME, .title = TITLE, .group = "Logic", .pins = PINS
#define END 255

/* A bus of pins as a number, the first pin is bit 0. */
static unsigned read_bus(ic_t *ic, const uint8_t *pins, int n)
{
    unsigned v = 0;
    for (int i = 0; i < n; i++) v |= (unsigned)ic_read(ic, pins[i]) << i;
    return v;
}
static void drive_bus(ic_t *ic, const uint8_t *pins, int n, unsigned v, bool on, ic_time delay)
{
    for (int i = 0; i < n; i++) ic_drive(ic, pins[i], on ? (int)(v >> i & 1) : -1, delay);
}

/* ---------------- gates: output, then its inputs ---------------------------- */
enum { AND, OR, XOR, NOT = 4, NAND = AND | NOT, NOR = OR | NOT, XNOR = XOR | NOT };
typedef struct { int what; double ns; uint8_t gate[6][10]; } gates_t;

static void gates_start(ic_t *ic)
{
    const gates_t *t = ic_model(ic)->data;
    for (int g = 0; g < 6 && t->gate[g][0] != t->gate[g][1]; g++) {
        int all = 1, any = 0, odd = 0;
        for (int i = 1; t->gate[g][i] != END; i++) { int v = ic_read(ic, t->gate[g][i]); all &= v; any |= v; odd ^= v; }
        int out = (t->what & 3) == AND ? all : (t->what & 3) == OR ? any : odd;
        ic_drive(ic, t->gate[g][0], out ^ (t->what >> 2), IC_NS(t->ns));
    }
}
static void gates_edge(ic_t *ic, int pin, int level) { (void)pin; (void)level; gates_start(ic); }

#define QUAD  "1A 1B 1Y> 2A 2B 2Y> GND- 3Y> 3A 3B 4Y> 4A 4B VCC+"
#define QUADS { { 2, 0, 1, END }, { 5, 3, 4, END }, { 7, 8, 9, END }, { 10, 11, 12, END } }
#define HEX   "1A 1Y> 2A 2Y> 3A 3Y> GND- 4Y> 4A 5Y> 5A 6Y> 6A VCC+"
#define HEXES { { 1, 0, END }, { 3, 2, END }, { 5, 4, END }, { 7, 8, END }, { 9, 10, END }, { 11, 12, END } }
#define TRIPLE  "1A 1B 2A 2B 2C 2Y> GND- 3Y> 3A 3B 3C 1Y> 1C VCC+"
#define TRIPLES { { 11, 0, 1, 12, END }, { 5, 2, 3, 4, END }, { 7, 8, 9, 10, END } }
#define DUAL  "1A 1B NC. 1C 1D 1Y> GND- 2Y> 2A 2B NC. 2C 2D VCC+"
#define DUALS { { 5, 0, 1, 3, 4, END }, { 7, 8, 9, 11, 12, END } }
#define GATES(ID, NAME, TITLE, PINS, WHAT, NS, BAND, ...) \
    static const gates_t ID##_table = { WHAT, NS, __VA_ARGS__ }; \
    static const ic_model_t ID = { CHIP(NAME, TITLE, PINS), .data = &ID##_table, .band = BAND, .start = gates_start, .on_edge = gates_edge }

GATES(hc00, "74HC00", "4 NAND gates", QUAD, NAND, 9, 0, QUADS);
GATES(hc02, "74HC02", "4 NOR gates", "1Y> 1A 1B 2Y> 2A 2B GND- 3A 3B 3Y> 4A 4B 4Y> VCC+", NOR, 9, 0, { { 0, 1, 2, END }, { 3, 4, 5, END }, { 9, 7, 8, END }, { 12, 10, 11, END } });
GATES(hc04, "74HC04", "6 inverters", HEX, NAND, 8, 0, HEXES);
GATES(hc08, "74HC08", "4 AND gates", QUAD, AND, 9, 0, QUADS);
GATES(hc10, "74HC10", "3 NAND gates with 3 inputs", TRIPLE, NAND, 9, 0, TRIPLES);
GATES(hc11, "74HC11", "3 AND gates with 3 inputs", TRIPLE, AND, 10, 0, TRIPLES);
GATES(hc14, "74HC14", "6 inverters with Schmitt trigger", HEX, NAND, 12, 0.9, HEXES);
GATES(hc20, "74HC20", "2 NAND gates with 4 inputs", DUAL, NAND, 9, 0, DUALS);
GATES(hc21, "74HC21", "2 AND gates with 4 inputs", DUAL, AND, 10, 0, DUALS);
GATES(hc27, "74HC27", "3 NOR gates with 3 inputs", TRIPLE, NOR, 9, 0, TRIPLES);
GATES(hc30, "74HC30", "NAND gate with 8 inputs", "A B C D E F GND- Y> NC. NC. G H NC. VCC+", NAND, 12, 0, { { 7, 0, 1, 2, 3, 4, 5, 10, 11, END } });
GATES(hc32, "74HC32", "4 OR gates", QUAD, OR, 9, 0, QUADS);
GATES(hc86, "74HC86", "4 XOR gates", QUAD, XOR, 11, 0, QUADS);

/* ---------------- buffers that can let go ------------------------------------ */
/* Groups: enable pin, level that enables, then input and output pairs. */
typedef struct { double ns; bool inverts; struct { uint8_t enable, level, pair[17]; } group[4]; } buffers_t;
static void buffers_start(ic_t *ic)
{
    const buffers_t *t = ic_model(ic)->data;
    for (int g = 0; g < 4 && t->group[g].pair[0] != t->group[g].pair[1]; g++) {
        bool on = ic_read(ic, t->group[g].enable) == t->group[g].level;
        for (const uint8_t *p = t->group[g].pair; *p != END; p += 2) ic_drive(ic, p[1], on ? ic_read(ic, p[0]) ^ t->inverts : -1, IC_NS(t->ns));
    }
}
static void buffers_edge(ic_t *ic, int pin, int level) { (void)pin; (void)level; buffers_start(ic); }
#define BUFFERS(ID, NAME, TITLE, PINS, ...) \
    static const buffers_t ID##_table = { __VA_ARGS__ }; \
    static const ic_model_t ID = { CHIP(NAME, TITLE, PINS), .data = &ID##_table, .start = buffers_start, .on_edge = buffers_edge }

#define FOUR(LEVEL) { { 0, LEVEL, { 1, 2, END } }, { 3, LEVEL, { 4, 5, END } }, { 9, LEVEL, { 8, 7, END } }, { 12, LEVEL, { 11, 10, END } } }
BUFFERS(hc125, "74HC125", "4 three-state buffers, on when OE is low", "/1OE 1A 1Y> /2OE 2A 2Y> GND- 3Y> 3A /3OE 4Y> 4A /4OE VCC+", 9, false, FOUR(0));
BUFFERS(hc126, "74HC126", "4 three-state buffers, on when OE is high", "1OE 1A 1Y> 2OE 2A 2Y> GND- 3Y> 3A 3OE 4Y> 4A 4OE VCC+", 9, false, FOUR(1));
BUFFERS(hc244, "74HC244", "8 three-state buffers", "/1OE 1A1 2Y4> 1A2 2Y3> 1A3 2Y2> 1A4 2Y1> GND- 2A1 1Y4> 2A2 1Y3> 2A3 1Y2> 2A4 1Y1> /2OE VCC+", 9, false,
    { { 0, 0, { 1, 17, 3, 15, 5, 13, 7, 11, END } }, { 18, 0, { 10, 8, 12, 6, 14, 4, 16, 2, END } } });

static void hc541_start(ic_t *ic)
{
    for (uint8_t i = 0; i < 8; i++) ic_drive(ic, 17 - i, !ic_read(ic, 0) && !ic_read(ic, 18) ? ic_read(ic, 1 + i) : -1, IC_NS(10));
}
static void hc541_edge(ic_t *ic, int pin, int level) { (void)pin; (void)level; hc541_start(ic); }
static const ic_model_t hc541 = { CHIP("74HC541", "8 three-state buffers, inputs opposite outputs", "/OE1 A1 A2 A3 A4 A5 A6 A7 A8 GND- Y8> Y7> Y6> Y5> Y4> Y3> Y2> Y1> /OE2 VCC+"), .start = hc541_start, .on_edge = hc541_edge };

static void hc245_start(ic_t *ic)
{
    bool on = !ic_read(ic, 18), to_b = ic_read(ic, 0);
    for (int i = 0; i < 8; i++) {
        int a = 1 + i, b = 17 - i;
        ic_drive(ic, to_b ? a : b, -1, 0);
        ic_drive(ic, to_b ? b : a, on ? ic_read(ic, to_b ? a : b) : -1, IC_NS(8));
    }
}
static void hc245_edge(ic_t *ic, int pin, int level) { (void)pin; (void)level; hc245_start(ic); }
static const ic_model_t hc245 = { CHIP("74HC245", "8 buffers in both directions", "DIR A1* A2* A3* A4* A5* A6* A7* A8* GND- B8* B7* B6* B5* B4* B3* B2* B1* /OE VCC+"), .start = hc245_start, .on_edge = hc245_edge };

/* ---------------- decoders and selectors --------------------------------------- */
static void hc138_start(ic_t *ic)
{
    static const uint8_t out[] = { 14, 13, 12, 11, 10, 9, 8, 6 };
    bool on = !ic_read(ic, 3) && !ic_read(ic, 4) && ic_read(ic, 5), active = ic_model(ic)->data != NULL;
    unsigned v = on ? 1u << (ic_read(ic, 0) | ic_read(ic, 1) << 1 | ic_read(ic, 2) << 2) : 0;
    drive_bus(ic, out, 8, active ? v : ~v, true, IC_NS(12));
}
static void hc138_edge(ic_t *ic, int pin, int level) { (void)pin; (void)level; hc138_start(ic); }
static const ic_model_t hc138 = { CHIP("74HC138", "Decoder 3 to 8, outputs low", "A0 A1 A2 /E1 /E2 E3 /Y7> GND- /Y6> /Y5> /Y4> /Y3> /Y2> /Y1> /Y0> VCC+"), .start = hc138_start, .on_edge = hc138_edge };
static const ic_model_t hc238 = { CHIP("74HC238", "Decoder 3 to 8, outputs high", "A0 A1 A2 /E1 /E2 E3 Y7> GND- Y6> Y5> Y4> Y3> Y2> Y1> Y0> VCC+"), .data = "high", .start = hc138_start, .on_edge = hc138_edge };

static void hc139_start(ic_t *ic)
{
    static const uint8_t out[2][4] = { { 3, 4, 5, 6 }, { 11, 10, 9, 8 } }, in[2][3] = { { 0, 1, 2 }, { 14, 13, 12 } };
    for (int k = 0; k < 2; k++) drive_bus(ic, out[k], 4, ic_read(ic, in[k][0]) ? 15 : ~(1u << read_bus(ic, in[k] + 1, 2)), true, IC_NS(11));
}
static void hc139_edge(ic_t *ic, int pin, int level) { (void)pin; (void)level; hc139_start(ic); }
static const ic_model_t hc139 = { CHIP("74HC139", "2 decoders 2 to 4", "/1E 1A0 1A1 /1Y0> /1Y1> /1Y2> /1Y3> GND- /2Y3> /2Y2> /2Y1> /2Y0> 2A1 2A0 /2E VCC+"), .start = hc139_start, .on_edge = hc139_edge };

static void hc151_start(ic_t *ic)
{
    static const uint8_t in[] = { 3, 2, 1, 0, 14, 13, 12, 11 }, select[] = { 10, 9, 8 };
    int v = !ic_read(ic, 6) && ic_read(ic, in[read_bus(ic, select, 3)]);
    ic_drive(ic, 4, v, IC_NS(17));
    ic_drive(ic, 5, !v, IC_NS(17));
}
static void hc151_edge(ic_t *ic, int pin, int level) { (void)pin; (void)level; hc151_start(ic); }
static const ic_model_t hc151 = { CHIP("74HC151", "Selector 1 of 8", "I3 I2 I1 I0 Y> /Y> /E GND- S2 S1 S0 I7 I6 I5 I4 VCC+"), .start = hc151_start, .on_edge = hc151_edge };

static void hc157_start(ic_t *ic)
{
    static const uint8_t a[] = { 1, 4, 10, 13 }, b[] = { 2, 5, 9, 12 }, y[] = { 3, 6, 8, 11 };
    drive_bus(ic, y, 4, ic_read(ic, 14) ? 0 : read_bus(ic, ic_read(ic, 0) ? b : a, 4), true, IC_NS(11));
}
static void hc157_edge(ic_t *ic, int pin, int level) { (void)pin; (void)level; hc157_start(ic); }
static const ic_model_t hc157 = { CHIP("74HC157", "4 selectors 1 of 2", "S 1I0 1I1 1Y> 2I0 2I1 2Y> GND- 3Y> 3I1 3I0 4Y> 4I1 4I0 /E VCC+"), .start = hc157_start, .on_edge = hc157_edge };

/* ---------------- flip-flops and latches ------------------------------------------ */
typedef struct { unsigned v, held; } register_t;

static void hc74_show(ic_t *ic)
{
    IC_STATE(register_t, r);
    static const uint8_t q[2][2] = { { 4, 5 }, { 8, 7 } };
    for (int k = 0; k < 2; k++) {
        int clear = !ic_read(ic, k ? 12 : 0), set = !ic_read(ic, k ? 9 : 3);
        if (clear != set) r->v = (r->v & ~(1u << k)) | (unsigned)set << k;
        ic_drive(ic, q[k][0], (int)(r->v >> k & 1) | set, IC_NS(14));
        ic_drive(ic, q[k][1], (int)(~r->v >> k & 1) | clear, IC_NS(14));
    }
}
static void hc74_edge(ic_t *ic, int pin, int level)
{
    IC_STATE(register_t, r);
    for (int k = 0; k < 2; k++) if (pin == (k ? 10 : 2) && level) r->v = (r->v & ~(1u << k)) | (unsigned)ic_read(ic, k ? 11 : 1) << k;
    if (pin != 1 && pin != 11) hc74_show(ic);
}
static const ic_model_t hc74 = { CHIP("74HC74", "2 D flip-flops", "/1CLR 1D 1CLK /1PRE 1Q> /1Q> GND- /2Q> 2Q> /2PRE 2CLK 2D /2CLR VCC+"), .state_size = sizeof(register_t), .start = hc74_show, .on_edge = hc74_edge };

/* Eight bits: pins of D and Q, clock or latch enable, and a pin that clears or lets go. */
typedef struct { uint8_t d[8], q[8], clock, other; bool latch, clears; } octal_t;
static void octal_show(ic_t *ic)
{
    const octal_t *t = ic_model(ic)->data;
    IC_STATE(register_t, r);
    int other = ic_read(ic, t->other);
    if (t->clears && !other) r->v = 0;
    if (t->latch && ic_read(ic, t->clock)) r->v = read_bus(ic, t->d, 8);
    drive_bus(ic, t->q, 8, r->v, t->clears || !other, IC_NS(14));
}
static void octal_edge(ic_t *ic, int pin, int level)
{
    const octal_t *t = ic_model(ic)->data;
    IC_STATE(register_t, r);
    if (!t->latch && pin == t->clock && level) r->v = read_bus(ic, t->d, 8);
    if (t->latch || pin == t->clock || pin == t->other) octal_show(ic);
}
#define OCTAL(ID, NAME, TITLE, PINS, ...) \
    static const octal_t ID##_table = { __VA_ARGS__ }; \
    static const ic_model_t ID = { CHIP(NAME, TITLE, PINS), .data = &ID##_table, .state_size = sizeof(register_t), .start = octal_show, .on_edge = octal_edge }
#define SPREAD_D { 2, 3, 6, 7, 12, 13, 16, 17 }
#define SPREAD_Q { 1, 4, 5, 8, 11, 14, 15, 18 }
#define ROW_D { 1, 2, 3, 4, 5, 6, 7, 8 }
#define ROW_Q { 18, 17, 16, 15, 14, 13, 12, 11 }
#define SPREAD(FIRST, CLOCK) FIRST " Q0> D0 D1 Q1> Q2> D2 D3 Q3> GND- " CLOCK " Q4> D4 D5 Q5> Q6> D6 D7 Q7> VCC+"
#define ROW(CLOCK) "/OE D0 D1 D2 D3 D4 D5 D6 D7 GND- " CLOCK " Q7> Q6> Q5> Q4> Q3> Q2> Q1> Q0> VCC+"
OCTAL(hc273, "74HC273", "8 D flip-flops with clear", SPREAD("/CLR", "CLK"), SPREAD_D, SPREAD_Q, 10, 0, false, true);
OCTAL(hc373, "74HC373", "8 latches, three-state", SPREAD("/OE", "LE"), SPREAD_D, SPREAD_Q, 10, 0, true, false);
OCTAL(hc374, "74HC374", "8 D flip-flops, three-state", SPREAD("/OE", "CLK"), SPREAD_D, SPREAD_Q, 10, 0, false, false);
OCTAL(hc573, "74HC573", "8 latches, three-state, inputs opposite outputs", ROW("LE"), ROW_D, ROW_Q, 10, 0, true, false);
OCTAL(hc574, "74HC574", "8 D flip-flops, three-state, inputs opposite outputs", ROW("CLK"), ROW_D, ROW_Q, 10, 0, false, false);

/* ---------------- shift registers --------------------------------------------------- */
static void hc595_show(ic_t *ic)
{
    static const uint8_t q[] = { 14, 0, 1, 2, 3, 4, 5, 6 };
    IC_STATE(register_t, r);
    if (!ic_read(ic, 9)) r->v = 0;
    drive_bus(ic, q, 8, r->held, !ic_read(ic, 12), IC_NS(15));
    ic_drive(ic, 8, (int)(r->v >> 7 & 1), IC_NS(15));
}
static void hc595_edge(ic_t *ic, int pin, int level)
{
    IC_STATE(register_t, r);
    if (pin == 10 && level && ic_read(ic, 9)) r->v = (r->v << 1 | (unsigned)ic_read(ic, 13)) & 0xff;
    if (pin == 11 && level) r->held = r->v;
    if (pin != 13) hc595_show(ic);
}
static const ic_model_t hc595 = { CHIP("74HC595", "Shift register, 8 outputs with latch", "QB> QC> QD> QE> QF> QG> QH> GND- QH'> /SRCLR SRCLK RCLK /OE SER QA> VCC+"), .state_size = sizeof(register_t), .start = hc595_show, .on_edge = hc595_edge };

static void hc165_show(ic_t *ic)
{
    static const uint8_t in[] = { 10, 11, 12, 13, 2, 3, 4, 5 };
    IC_STATE(register_t, r);
    if (!ic_read(ic, 0)) r->v = read_bus(ic, in, 8);
    ic_drive(ic, 8, (int)(r->v >> 7 & 1), IC_NS(15));
    ic_drive(ic, 6, !(r->v >> 7 & 1), IC_NS(15));
}
static void hc165_edge(ic_t *ic, int pin, int level)
{
    IC_STATE(register_t, r);
    if ((pin == 1 || pin == 14) && level && ic_read(ic, 0) && !ic_read(ic, pin == 1 ? 14 : 1)) r->v = (r->v << 1 | (unsigned)ic_read(ic, 9)) & 0xff;
    hc165_show(ic);
}
static const ic_model_t hc165 = { CHIP("74HC165", "Shift register, 8 inputs", "SH//LD CLK E F G H /QH> GND- QH> SER A B C D CLKINH VCC+"), .state_size = sizeof(register_t), .start = hc165_show, .on_edge = hc165_edge };

static void hc164_show(ic_t *ic)
{
    static const uint8_t q[] = { 2, 3, 4, 5, 9, 10, 11, 12 };
    IC_STATE(register_t, r);
    if (!ic_read(ic, 8)) r->v = 0;
    drive_bus(ic, q, 8, r->v, true, IC_NS(14));
}
static void hc164_edge(ic_t *ic, int pin, int level)
{
    IC_STATE(register_t, r);
    if (pin == 7 && level && ic_read(ic, 8)) r->v = (r->v << 1 | (unsigned)(ic_read(ic, 0) & ic_read(ic, 1))) & 0xff;
    if (pin >= 7) hc164_show(ic);
}
static const ic_model_t hc164 = { CHIP("74HC164", "Shift register, 8 outputs", "A B QA> QB> QC> QD> GND- CLK /CLR QE> QF> QG> QH> VCC+"), .state_size = sizeof(register_t), .start = hc164_show, .on_edge = hc164_edge };

/* ---------------- counters ------------------------------------------------------------ */
static void hc163_show(ic_t *ic)
{
    static const uint8_t q[] = { 13, 12, 11, 10 };
    IC_STATE(register_t, r);
    if (ic_model(ic)->data && !ic_read(ic, 0)) r->v = 0;      /* the 161 clears at once, the 163 with the clock */
    drive_bus(ic, q, 4, r->v, true, IC_NS(15));
    ic_drive(ic, 14, r->v == 15 && ic_read(ic, 9), IC_NS(15));
}
static void hc163_edge(ic_t *ic, int pin, int level)
{
    static const uint8_t in[] = { 2, 3, 4, 5 };
    IC_STATE(register_t, r);
    if (pin == 1 && level) {
        if (!ic_read(ic, 0)) r->v = 0;
        else if (!ic_read(ic, 8)) r->v = read_bus(ic, in, 4);
        else if (ic_read(ic, 6) && ic_read(ic, 9)) r->v = (r->v + 1) & 15;
    }
    hc163_show(ic);
}
#define COUNTER "/CLR CLK A B C D ENP GND- /LOAD ENT QD> QC> QB> QA> RCO> VCC+"
static const ic_model_t hc161 = { CHIP("74HC161", "Counter 0 to 15, clears at once", COUNTER), .data = "at once", .state_size = sizeof(register_t), .start = hc163_show, .on_edge = hc163_edge };
static const ic_model_t hc163 = { CHIP("74HC163", "Counter 0 to 15, clears with the clock", COUNTER), .state_size = sizeof(register_t), .start = hc163_show, .on_edge = hc163_edge };

static void hc4017_show(ic_t *ic)
{
    static const uint8_t q[] = { 2, 1, 3, 6, 9, 0, 4, 5, 8, 10 };
    IC_STATE(register_t, r);
    if (ic_read(ic, 14)) r->v = 0;
    drive_bus(ic, q, 10, 1u << r->v, true, IC_NS(18));
    ic_drive(ic, 11, r->v < 5, IC_NS(18));
}
static void hc4017_edge(ic_t *ic, int pin, int level)
{
    IC_STATE(register_t, r);
    bool clock = pin == 13 ? level && !ic_read(ic, 12) : pin == 12 && !level && ic_read(ic, 13);
    if (clock && !ic_read(ic, 14)) r->v = (r->v + 1) % 10;
    hc4017_show(ic);
}
static const ic_model_t hc4017 = { CHIP("74HC4017", "Counter with 10 outputs, also CD4017", "Q5> Q1> Q0> Q2> Q6> Q7> Q3> GND- Q8> Q4> Q9> CO> CLKINH CLK RST VCC+"), .state_size = sizeof(register_t), .start = hc4017_show, .on_edge = hc4017_edge };

static void hc4040_show(ic_t *ic)
{
    static const uint8_t q[] = { 8, 6, 5, 4, 2, 1, 3, 12, 11, 13, 14, 0 };
    IC_STATE(register_t, r);
    if (ic_read(ic, 10)) r->v = 0;
    drive_bus(ic, q, 12, r->v, true, IC_NS(17));
}
static void hc4040_edge(ic_t *ic, int pin, int level)
{
    IC_STATE(register_t, r);
    if (pin == 9 && !level && !ic_read(ic, 10)) r->v = (r->v + 1) & 0xfff;
    hc4040_show(ic);
}
static const ic_model_t hc4040 = { CHIP("74HC4040", "Counter with 12 bits, also CD4040", "Q11> Q5> Q4> Q6> Q3> Q2> Q1> GND- Q0> CLK CLR Q8> Q7> Q9> Q10> VCC+"), .state_size = sizeof(register_t), .start = hc4040_show, .on_edge = hc4040_edge };

const ic_model_t *const logic_models[] = { &hc00, &hc02, &hc04, &hc08, &hc10, &hc11, &hc14, &hc20, &hc21, &hc27, &hc30, &hc32, &hc86, &hc125, &hc126, &hc244, &hc245, &hc541,
    &hc138, &hc139, &hc151, &hc157, &hc238, &hc74, &hc273, &hc373, &hc374, &hc573, &hc574, &hc164, &hc165, &hc595, &hc161, &hc163, &hc4017, &hc4040, NULL };
