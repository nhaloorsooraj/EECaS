/* i2c.c - turns the edges of SDA and SCL into whole bytes for chips with an ic_i2c_t. */
#include "engine.h"

#define SDA_OHMS  30.0
#define SDA_DELAY IC_NS(300)

enum { IDLE, ADDRESS, WRITE, READ };

static void sda(ic_t *ic, int level)
{
    if (level) ic_release(ic, ic->bus.sda, SDA_DELAY);
    else ic_drive_from(ic, ic->bus.sda, ic->ground, 0, SDA_OHMS, SDA_DELAY);
}

static void next_byte(ic_t *ic)
{
    ic->bus.shift = ic->model->i2c->read(ic, ic->bus.index++);
    ic->bus.bits = 0;
    sda(ic, ic->bus.shift >> 7 & 1);
}

static void clock_fell(ic_t *ic)
{
    const ic_i2c_t *chip = ic->model->i2c;
    bool last = ic->bus.bits == 9;
    if (ic->bus.phase == READ) {
        if (ic->bus.bits < 8) sda(ic, ic->bus.shift >> (7 - ic->bus.bits) & 1);
        else if (!last) sda(ic, 1);           /* the master answers */
        else next_byte(ic);
    } else if (ic->bus.bits == 8) {
        bool mine = true;
        if (ic->bus.phase == WRITE) chip->write(ic, (uint8_t)ic->bus.shift, ic->bus.index++);
        else {
            ic->bus.reading = ic->bus.shift & 1;
            ic->bus.index = 0;
            mine = chip->start(ic, ic->bus.shift >> 1, ic->bus.reading);
        }
        if (mine) sda(ic, 0); else ic->bus.phase = IDLE;
    } else if (last) {                        /* the answer is over */
        sda(ic, 1);
        ic->bus.bits = ic->bus.shift = 0;
        ic->bus.phase = ic->bus.phase == ADDRESS && ic->bus.reading ? READ : WRITE;
        if (ic->bus.phase == READ) next_byte(ic);
    }
}

void i2c_edge(ic_t *ic, int pin, int level)
{
    if (pin == ic->bus.sda) {
        if (!ic_read(ic, ic->bus.scl)) return;
        if (ic->bus.phase != IDLE && level && ic->model->i2c->stop) ic->model->i2c->stop(ic);
        ic->bus.phase = level ? IDLE : ADDRESS;          /* STOP, or START */
        ic->bus.bits = ic->bus.shift = 0;
        sda(ic, 1);
    } else if (ic->bus.phase == IDLE) return;
    else if (!level) clock_fell(ic);
    else {
        int bit = ic_read(ic, ic->bus.sda);
        if (ic->bus.phase != READ && ic->bus.bits < 8) ic->bus.shift = (ic->bus.shift << 1 | bit) & 0xff;
        if (ic->bus.phase == READ && ic->bus.bits == 8 && bit) ic->bus.phase = IDLE;      /* the master has enough */
        else ic->bus.bits++;
    }
}
