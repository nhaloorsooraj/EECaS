/* devices.h - what devices.c (displays) and parts.c (custom parts) share. */
#ifndef DEVICES_H
#define DEVICES_H
#include "rp2040emu_api.h"
#include "behaviour.h"
#include "../rp2040/rp2040.h"
#include "../icsim/include/icsim.h"

enum { OLED, LCD_I2C, LCD, PART };
#define MAX_DEV    32
#define MAX_NETS   512
#define HIGH_VOLTS 1.5
#define MAX_CHIPS  24

typedef struct {
    int      kind, addr, sda, scl, w, h, col_offset;
    int      rs, rw, e, d[8];
    rp2040_t *sys;
    uint32_t version;
    char     *key;                    /* the same key again: the device keeps its state */
    /* bit-banged I2C target */
    int      bits, shift;             /* bits < 0: not listening */
    bool     got_addr, first, acking;
    /* SSD1306 / SH1106 */
    uint8_t  ram[8][132], cmd, arg[8];
    int      control, nargs, want;
    int      mode, col, page, col0, col1, page0, page1, start, offset;
    bool     on, invert, all_on, flip_x, flip_y;
    /* HD44780 */
    uint8_t  dd[128], cg[64], port;
    int      ac, high, shift_x;
    bool     to_cg, nibbles, two_line, inc, autoshift, cursor, blink, light;
    /* custom part */
    behaviour_t *part;
    bool     started, reading;
    int      index;                   /* bytes since the bus transfer started */
    int      i2c_was, spi_was;        /* last levels of the bus pins */
    int      spi_bits, spi_in, spi_out;
    double   rx_at, tx_at;            /* uart: when the next bit is due, 0 = idle */
    int      rx_bit, rx_byte, tx_bit, tx_byte;
} dev_t_;

/* A wire of the circuit that custom parts are connected to. */
typedef struct {
    int      id, gpio;                /* gpio -1: not on this Pico */
    double   rest;                    /* volts from the circuit when neither part nor Pico drives it, NAN = none */
    double   volts;
    bool     high, changed;
    double   rose, fell, pulse, period, top;
    int      sent;                    /* level given to the pad: 0, 1, -1 released, -2 unknown */
    int      node;                    /* in the IC engine, -1 if it does not have this net */
    ic_t     *pad, *other;            /* ports there: the Pico's, and that of everything else outside the engine */
} net_t;

/* A chip of the IC engine on the hardware I2C. */
typedef struct {
    vcd_t     *v;
    ic_t      *ic;
    i2c_dev_t *dev;
    int       sda, scl, index;
} chip_t;

struct vcd {                          /* what sys->vcd points to here */
    rp2040_t *sys;
    pins_t   last;
    int      n;
    dev_t_   dev[MAX_DEV];
    net_t    net[MAX_NETS];
    int      nets;
    pins_t   oe;                      /* as last seen */
    pins_t   pads;                    /* GPIOs among the nets */
    icsim_t  *sim;                    /* the circuit in the IC engine, or NULL */
    char     problem[200];
    double   planned;                 /* us, where the emulator stops next */
    chip_t   chip[MAX_CHIPS];
    int      chips;
    bool     busy, fresh;             /* fresh: new parts wait for the first voltages to power on */
};

/* Volts of a pin that is high. */
static inline double high_volts(rp2040_t *e) { return e->avr ? 5.0 : 3.3; }
void   pad_volts(rp2040_t *e, int gpio, double volts);       /* for the analog converter. Below 0: nothing connected */

/* circuit.c */
void   circuit_parse(vcd_t *v, vcd_t *old, char *line);
void   circuit_start(vcd_t *v, vcd_t *old);
void   circuit_sync(vcd_t *v);
double circuit_next(vcd_t *v);
bool   circuit_advance(vcd_t *v);     /* false if nothing but voltages changed */
void   circuit_addresses(vcd_t *v);
int    circuit_states(vcd_t *v, char *out, int max);

/* scope.c */
void   scope_rewire(emu_t *e);
void   scope_forget(emu_t *e);
double scope_next(emu_t *e);          /* us, INFINITY while it is off */
void   scope_tick(emu_t *e);

/* logic.c */
void   logic_rewire(emu_t *e);
void   logic_forget(emu_t *e);
void   logic_pads(emu_t *e);

/* parts.c */
void   url_decode(char *s);
int    find_net(vcd_t *v, vcd_t *old, int id, int gpio);
double net_source(vcd_t *v, int k, double *pull);      /* what parts and circuit put on a net, without the Pico. NAN = nothing */
bool part_parse(vcd_t *v, vcd_t *old, dev_t_ *d, char *line);
void parts_start(vcd_t *v);           /* all wires are known: power on the new ones */
void parts_attach(i2c_dev_t *t);
void parts_settle(vcd_t *v);
int  part_frame(dev_t_ *d, uint32_t *version, int *w, int *h, int *flags, uint8_t *buf, int max);
#endif
