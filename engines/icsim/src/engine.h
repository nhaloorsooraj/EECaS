/* engine.h - shared by engine.c, solver.c and registry.c. Models use only icsim.h. */
#ifndef ENGINE_H
#define ENGINE_H
#include "../include/icsim.h"

#define MAX_IC_PINS 40
#define WATCHES     8                         /* of a model, besides one for each pin and one for the supply */
#define TIMERS      4
#define PARAMS      8

typedef struct { char name[16]; int kind; } pin_info_t;
typedef struct { char name[24], unit[48], text[136]; double value; } param_info_t;      /* unit: or the texts to choose from */

/* What an output does: a voltage behind a resistance. g = 0: let go. */
typedef struct { int ref; double offset, g; } drive_t;

typedef struct {
    int     node, kind;
    drive_t now, next;
    ic_time due;                              /* of `next` */
} ic_pin_t;

typedef struct {
    int     node, other;                      /* node -1: not in use. other -1: 0 V */
    double  factor, offset, band;
    bool    above;
    ic_time due;
} watch_t;

struct ic {
    icsim_t *sim;
    const ic_model_t *model;
    char    name[48], note[96];
    int     pins;
    ic_pin_t pin[MAX_IC_PINS];
    int     supply, ground;                   /* pins, -1 if none */
    watch_t watch[MAX_IC_PINS + 1 + WATCHES]; /* pins, supply, the model's */
    ic_time timer[TIMERS];
    int     params;
    param_info_t param[PARAMS];
    void    *state;
    bool    powered, adopted;
    int     changes;                          /* of outputs, since `counted` */
    ic_time counted;
    int     inner;                            /* parts inside */
    struct { int sda, scl, phase, bits, shift, index; bool reading; } bus;      /* of a chip with i2c */
    ic_time due;                              /* the earliest of all above */
};

typedef struct { char name[32]; int node; } name_t;
typedef struct { int ic, index; } link_t;

typedef struct {
    bool    fixed;
    double  v0, v1;                           /* at the start and the end of the block's step */
    int     block, row;
    link_t  *drives, *watches, *followers;    /* pins that drive it, watches on it, drives that refer to it */
    int     ndrives, nwatches, nfollowers;
} node_t;

typedef struct {                              /* nets that have to be solved together */
    int     *node, n, *ic, nic;
    bool    memory, nonlinear, dirty;
    ic_time t0, t1;
    double  dt, last;                         /* seconds: the step to try next, and the last one that was exact enough */
} block_t;

struct icsim {
    ic_time now;
    node_t  *node;
    int     nodes, node_room;
    ic_t    **ic;
    int     ics, ic_room;
    block_t *block;
    int     blocks;
    double  *work;                            /* for the largest block */
    name_t  *net;
    int     nets, net_room;
    unsigned events;
    void    (*look)(void *of, ic_time now);
    void    *look_of;
    bool    ready;
};

struct ic_solve {
    icsim_t *sim;
    block_t *block;
    double  *g, *i, *v;                       /* matrix, currents, the voltages tried */
    double  dt;
    bool    settling, limited;
};

void   solve_block(icsim_t *, block_t *);     /* from sim->now on */
double node_volts(icsim_t *, int node);
void   arrive(icsim_t *, block_t *);
void   i2c_edge(ic_t *, int pin, int level);  /* i2c.c */
void  *grow(void *list, int count, int *room, size_t size);
int    read_pins(const ic_model_t *, pin_info_t *);
int    read_params(const ic_model_t *, param_info_t *);
#endif
