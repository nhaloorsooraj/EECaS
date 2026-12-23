/* behaviour.h - what a custom part does, a Lua program (see behaviour.c). */
#ifndef BEHAVIOUR_H
#define BEHAVIOUR_H
#include <stdbool.h>
#include <stdint.h>

#define MAX_PINS 100

typedef struct behaviour behaviour_t;

/* What the part sees of the circuit and does to it. Filled in by the owner (devices.c). */
typedef struct {
    int    net;
    double volts;                    /* on the net, NAN if nothing drives it */
    bool   high;
    double drive, pull;              /* set by the part, NAN = released */
    double duty, pulse, period;      /* of the signal; times in us */
    double top;                      /* its voltage when high */
} part_pin_t;

enum { ON_RISE = 1, ON_FALL, ON_CHANGE, ON_I2C_START, ON_I2C_RECEIVE, ON_I2C_SEND, ON_I2C_STOP,
       ON_SPI_START, ON_SPI_RECEIVE, ON_SPI_STOP, ON_UART_RECEIVE };

struct bus_pins { int pin[4]; bool used; };

/* Makes a part with these pin names ('\n' between them) that runs the Lua program `code`. NULL on an error: "line 3: ..." in err. */
behaviour_t *behaviour_new(const char *names, const char *code, double supply, char *err, int max);
void   behaviour_free(behaviour_t *b);

part_pin_t *behaviour_pins(behaviour_t *b, int *count);
void   behaviour_start(behaviour_t *b, double now);                      /* power on */
void   behaviour_set_time(behaviour_t *b, double now);                   /* us */
void   behaviour_fire(behaviour_t *b, int event, int pin);               /* pin: for the first three, else -1 */
void   behaviour_follow(behaviour_t *b);                                 /* runs the "always" rules */
double behaviour_next(behaviour_t *b);                                   /* time of the next timer */
void   behaviour_timers(behaviour_t *b);                                 /* runs the timers that are due */
bool   behaviour_input(behaviour_t *b, const char *name, double value);  /* a slider moved */
void   behaviour_bus_byte(behaviour_t *b, int byte, int index);          /* for the receive events */
int    behaviour_reply(behaviour_t *b);
void   behaviour_fail(behaviour_t *b, const char *why);

/* i2c: SDA SCL. spi: SCK MOSI MISO CS. uart: RX TX, seen from the part. Pins not given are -1. */
const struct bus_pins *behaviour_i2c(behaviour_t *b, int *address);
const struct bus_pins *behaviour_spi(behaviour_t *b, int *mode);
const struct bus_pins *behaviour_uart(behaviour_t *b, double *baud);
int    behaviour_uart_next(behaviour_t *b);                              /* byte to transmit, or -1 */

typedef struct {
    double angle, rpm, light;
    int    color;                    /* 0xRRGGBB, or -1 for the part's own */
    const char *text, *error;
    int    width, height;            /* screen, 0 if none */
    const uint8_t *pixels;           /* RGB */
    uint32_t version;
} part_look_t;
part_look_t behaviour_look(behaviour_t *b);

const uint8_t *font_column(int ch);  /* 5 columns of a character, top pixel in bit 0 (devices.c) */
#endif
