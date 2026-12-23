/*
 * icsim.h - simulates ICs by what they do, with the resistors, capacitors and transistors around them.
 *
 * Every net has a voltage. A net that only joins IC pins is solved with one division, so logic costs almost nothing;
 * nets joined by analog parts are solved together, with steps that follow the signal. ICs sleep until an input crosses
 * its threshold or their timer is due. Time is in picoseconds, so the same circuit always gives the same result.
 *
 * A new IC is one entry in a file of models/, and its list in src/registry.c.
 */
#ifndef ICSIM_H
#define ICSIM_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef int64_t ic_time;                      /* picoseconds */
#define IC_NEVER INT64_MAX
#define IC_NS(x) ((ic_time)((x) * 1e3))
#define IC_US(x) ((ic_time)((x) * 1e6))
#define IC_MS(x) ((ic_time)((x) * 1e9))

typedef struct icsim icsim_t;
typedef struct ic ic_t;                       /* one placed part */
typedef struct ic_solve ic_solve_t;           /* one calculation of voltages */

/* ---------------- for models ---------------------------------------------- */
enum { IC_IN, IC_OUT, IC_IO, IC_PASSIVE, IC_SUPPLY, IC_GROUND, IC_UNUSED };
enum { IC_CMOS, IC_TTL };                     /* inputs switch at half the supply, or at 1.4 V */

typedef struct {                              /* a chip on an I2C bus handles whole bytes */
    bool (*start)(ic_t *, int address, bool reading);      /* 7-bit address; true = this is me */
    void (*write)(ic_t *, uint8_t byte, int index);
    uint8_t (*read)(ic_t *, int index);
    void (*stop)(ic_t *);
    const char *sda, *scl;
} ic_i2c_t;

typedef struct {
    const char *name, *title, *group;         /* "74HC00", "4 NAND gates", "Logic" */
    /* In the order of the pin numbers. A mark behind the name: none input, > output, * both, = analog, + supply, - ground, . unused */
    const char *pins;
    const char *params;                       /* "capacitance=100n:F wave=sine:sine|square ...", shown in Properties */
    size_t state_size;                        /* zeroed when the part is placed */
    const void *data;                         /* what differs within a family */
    int  input;                               /* IC_CMOS or IC_TTL */
    double band;                              /* V between the thresholds up and down, 0 = 0.3 */
    const ic_i2c_t *i2c;

    void (*build)(ic_t *);                    /* once: parts inside the chip */
    void (*start)(ic_t *);                    /* power on */
    void (*on_edge)(ic_t *, int pin, int level);
    void (*on_timer)(ic_t *, int id);
    void (*on_threshold)(ic_t *, int id, int above);

    /* Analog parts. They are solved with all nets they touch. */
    void (*load)(ic_t *, ic_solve_t *);       /* adds its conductances and currents */
    double (*error)(ic_t *, ic_solve_t *);    /* parts with a memory: works out the new state; 1 = as inexact as allowed */
    void (*on_step)(ic_t *, double share, double dt);      /* takes the new state, or only a share of the way to it */
    bool nonlinear;
    double (*value)(ic_t *, const char *what);             /* for icsim_value() */
    void (*hear)(ic_t *, const char *bytes, int n);        /* what the user says to it, such as the text typed on a phone */
    int  (*talk)(ic_t *, char *out, int max);              /* and what it says to the user: gives how many bytes, each only once */
} ic_model_t;

void  *ic_state(ic_t *);
const ic_model_t *ic_model(ic_t *);
double ic_param(ic_t *, const char *name);
const char *ic_text(ic_t *, const char *name);              /* a parameter that is no number */
int    ic_pin(ic_t *, const char *name);      /* number in the list, -1 if there is none */
int    ic_read(ic_t *, int pin);
double ic_volts(ic_t *, int pin);
double ic_supply(ic_t *);                     /* volts between supply and ground */
ic_time ic_now(ic_t *);

void   ic_drive(ic_t *, int pin, int level, ic_time delay);                 /* to a supply rail; -1 lets go */
void   ic_drive_from(ic_t *, int pin, int rail_pin, double offset, double ohms, ic_time delay);      /* any pin as reference, -1 for 0 V */
void   ic_release(ic_t *, int pin, ic_time delay);
void   ic_timer(ic_t *, int id, ic_time after);                             /* id 0 to 3; a negative time stops it */
void   ic_watch(ic_t *, int id, int pin, int other, double factor, double offset, double band);       /* volts(pin) against factor * volts(other) + offset; id 0 to 7 */
void   ic_note(ic_t *, const char *text);                                   /* a message at the part */
ic_t  *ic_inside(ic_t *, const char *model, const char *params, const int *pins);      /* in build(): a part between these pins */

/* in load() and error() */
double ics_volts(ic_t *, ic_solve_t *, int pin);
double ics_dt(ic_solve_t *);                  /* seconds */
double ics_time(ic_t *, ic_solve_t *);        /* seconds, at the end of the step */
bool   ics_settling(ic_solve_t *);            /* a jump: time stands still, memories keep their value */
void   ics_conductance(ic_t *, ic_solve_t *, int a, int b, double siemens);
void   ics_current(ic_t *, ic_solve_t *, int from, int to, double amps);
void   ics_transfer(ic_t *, ic_solve_t *, int from, int to, int plus, int minus, double siemens);     /* current by the voltage elsewhere */
void   ics_limited(ic_solve_t *);             /* the voltage was held back: calculate again */

/* ---------------- for hosts ------------------------------------------------ */
int    icsim_models(const ic_model_t *const **list);
const ic_model_t *icsim_find(const char *name);
double icsim_number(const char *text);        /* 4k7, 100n, 2.2u, 1M */
int    icsim_describe(char *json, int max);   /* all models with their pins and parameters */

icsim_t *icsim_new(void);
void   icsim_free(icsim_t *);
int    icsim_node(icsim_t *);                 /* a net */
void   icsim_fix(icsim_t *, int node, double volts);       /* ground and supplies */
ic_t  *icsim_add(icsim_t *, const char *model, const char *name, const char *params, const int *nodes);    /* NULL: no such model */
void   icsim_ready(icsim_t *, icsim_t *before, ic_time now);      /* all parts are there; those of `before` with the same name go on */

/* A circuit from text, before icsim_ready(). Lines: "fix NET VOLTS", "part NAME MODEL PARAMS NET,NET,..." with "-" for no parameters, or a pin
 * that is not connected. Unknown models are left out and named in `problem`. */
icsim_t *icsim_read(const char *text, char *problem, int max);
int    icsim_net(icsim_t *, const char *name);       /* node of a net, -1 if there is none */
ic_t  *icsim_part(icsim_t *, const char *name);      /* NULL if there is none */
int    icsim_nets(icsim_t *);
const char *icsim_net_name(icsim_t *, int index);
int    icsim_parts(icsim_t *);
ic_t  *icsim_part_at(icsim_t *, int index);
const char *icsim_name(ic_t *);
int    icsim_level(ic_t *port);                      /* of the net at a port, with hysteresis */
/* For a host whose I2C does not draw edges: calls the chip's functions directly. NULL if it has none. */
const ic_i2c_t *icsim_i2c(ic_t *);
int    icsim_pin_node(ic_t *, const char *pin);

void   icsim_run(icsim_t *, ic_time until);
unsigned icsim_events(icsim_t *);             /* counts what parts did: while it stays the same, only voltages moved */
ic_time icsim_next(icsim_t *);                /* when something happens next */
double icsim_volts(icsim_t *, int node);      /* NAN if nothing holds it */
bool   icsim_shorted(icsim_t *, int node);    /* two strong outputs against each other */
void   icsim_set(ic_t *, const char *param, double value);
void   icsim_port(ic_t *, double volts, double ohms);      /* for the model "port": what the world outside does */
void   icsim_look(icsim_t *, void (*look)(void *of, ic_time now), void *of);      /* called after every event, for a recorder */
const char *icsim_note(ic_t *);
double icsim_value(ic_t *, const char *what); /* "rpm", "turns", "amps", "hertz" or "count" of parts that have it, else NAN */
void   icsim_hear(ic_t *, const char *bytes, int n);
int    icsim_talk(ic_t *, char *out, int max);              /* -1: this part never says anything */

#define IC_STATE(TYPE, NAME) TYPE *NAME = ic_state(ic)
#endif
