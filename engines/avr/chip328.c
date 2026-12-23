/*
 * chip328.c - the ATmega328P of simavr, without the parts that atmega.c brings itself: timers, serial port, SPI, I2C.
 */
#include "../../thirdparty/simavr/sim/sim_avr.h"

#define SIM_VECTOR_SIZE 4
#define SIM_MMCU        "atmega328p"
#define SIM_CORENAME    mega328p
#define _AVR_IO_H_
#define __ASSEMBLER__
#include "../../thirdparty/simavr/sim/avr/iom328p.h"

void mx8_init(struct avr_t *avr);
void mx8_reset(struct avr_t *avr);
#include "../../thirdparty/simavr/sim/sim_megax8.h"

void atmega_parts(avr_t *avr);

void mx8_init(avr_t *avr)
{
    struct mcu_t *m = (struct mcu_t *)avr;
    avr_ioport_init(avr, &m->portb);
    avr_ioport_init(avr, &m->portc);
    avr_ioport_init(avr, &m->portd);
    avr_eeprom_init(avr, &m->eeprom);
    avr_flash_init(avr, &m->selfprog);
    avr_watchdog_init(avr, &m->watchdog);
    avr_extint_init(avr, &m->extint);
    avr_acomp_init(avr, &m->acomp);
    avr_adc_init(avr, &m->adc);
    atmega_parts(avr);
}
/* simavr does this after its parts are reset, and what the watchdog plans there would be late by all that ran before. */
void mx8_reset(avr_t *avr) { avr->cycle = 0; }

static avr_t *make(void) { return avr_core_allocate(&mega328p.core, sizeof(struct mcu_t)); }
avr_kind_t chip328 = { .names = { "atmega328p" }, .make = make };
