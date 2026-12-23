/* drivers.c - chips that switch motors, relays and lamps. Their outputs are resistances that fit the loss at rated current. */
#include "../include/icsim.h"

#define SWITCH_DELAY IC_US(1)

/* Half bridges: input, output, enable, pin that the low side goes to. */
typedef struct { const char *motor_supply; double high_ohms, low_ohms; uint8_t half[4][4]; } bridge_t;

static void bridge_start(ic_t *ic)
{
    const bridge_t *t = ic_model(ic)->data;
    int top = ic_pin(ic, t->motor_supply);
    for (int k = 0; k < 4; k++) {
        const uint8_t *h = t->half[k];
        if (!ic_read(ic, h[2])) ic_release(ic, h[1], SWITCH_DELAY);
        else if (ic_read(ic, h[0])) ic_drive_from(ic, h[1], top, 0, t->high_ohms, SWITCH_DELAY);
        else ic_drive_from(ic, h[1], h[3], 0, t->low_ohms, SWITCH_DELAY);
    }
}
static void bridge_edge(ic_t *ic, int pin, int level) { (void)pin; (void)level; bridge_start(ic); }

static const bridge_t l298_table = { "VS", 1.2, 1.2, { { 4, 1, 5, 0 }, { 6, 2, 5, 0 }, { 9, 12, 10, 14 }, { 11, 13, 10, 14 } } };
static const ic_model_t l298 = { .name = "L298", .title = "2 motor bridges, 2 A", .group = "Drivers", .pins = "SENSEA= OUT1> OUT2> VS= IN1 ENA IN2 GND- VSS+ IN3 ENB IN4 OUT3> OUT4> SENSEB=",
    .input = IC_TTL, .data = &l298_table, .start = bridge_start, .on_edge = bridge_edge };

static const bridge_t l293_table = { "VCC2", 2.3, 2, { { 1, 2, 0, 3 }, { 6, 5, 0, 3 }, { 9, 10, 8, 3 }, { 14, 13, 8, 3 } } };
static void l293_build(ic_t *ic)              /* the clamp diodes */
{
    static const uint8_t out[] = { 2, 5, 10, 13 };
    for (int k = 0; k < 4; k++) { ic_inside(ic, "D", NULL, (int[]){ 3, out[k] }); ic_inside(ic, "D", NULL, (int[]){ out[k], 7 }); }
}
static const ic_model_t l293 = { .name = "L293D", .title = "2 motor bridges, 0.6 A, with diodes", .group = "Drivers", .pins = "EN12 1A 1Y> GND- GND- 2Y> 2A VCC2= EN34 3A 3Y> GND- GND- 4Y> 4A VCC1+",
    .input = IC_TTL, .data = &l293_table, .build = l293_build, .start = bridge_start, .on_edge = bridge_edge };

/* Darlington arrays: a high input pulls the opposite output down. */
static void uln_build(ic_t *ic)
{
    int n = *(const int *)ic_model(ic)->data;
    for (int k = 0; k < n; k++) {
        ic_inside(ic, "R", "ohms=10k", (int[]){ k, n });
        ic_inside(ic, "D", NULL, (int[]){ 2 * n + 1 - k, n + 1 });
    }
}
static void uln_edge(ic_t *ic, int pin, int level)
{
    int n = *(const int *)ic_model(ic)->data, out = 2 * n + 1 - pin;
    if (level) ic_drive_from(ic, out, n, 0, 5, SWITCH_DELAY); else ic_release(ic, out, SWITCH_DELAY);
}
static void uln_start(ic_t *ic) { for (int k = 0; k < *(const int *)ic_model(ic)->data; k++) uln_edge(ic, k, ic_read(ic, k)); }
static const int SEVEN = 7, EIGHT = 8;
#define ULN(NAME, TITLE, PINS, N) { .name = NAME, .title = TITLE, .group = "Drivers", .pins = PINS, .input = IC_TTL, .data = &N, .build = uln_build, .start = uln_start, .on_edge = uln_edge }
static const ic_model_t uln2003 = ULN("ULN2003", "7 switches to ground, 0.5 A", "1B 2B 3B 4B 5B 6B 7B GND- COM= 7C> 6C> 5C> 4C> 3C> 2C> 1C>", SEVEN);
static const ic_model_t uln2803 = ULN("ULN2803", "8 switches to ground, 0.5 A", "1B 2B 3B 4B 5B 6B 7B 8B GND- COM= 8C> 7C> 6C> 5C> 4C> 3C> 2C> 1C>", EIGHT);

const ic_model_t *const driver_models[] = { &l298, &l293, &uln2003, &uln2803, NULL };
