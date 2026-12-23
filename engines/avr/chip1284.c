/*
 * chip1284.c - the ATmega1284P of simavr, without the parts that atmega.c brings itself.
 */
#include "../../thirdparty/simavr/sim/sim_avr.h"

#define SIM_MMCU     "atmega1284p"
#define SIM_CORENAME mega1284p
#define _AVR_IO_H_
#define __ASSEMBLER__
#include "../../thirdparty/simavr/sim/avr/iom1284p.h"
#include "../../thirdparty/simavr/sim/sim_megax4.h"

void atmega_parts(avr_t *avr);

void mx4_init(avr_t *avr)
{
    struct mcu_t *m = (struct mcu_t *)avr;
    avr_ioport_init(avr, &m->porta);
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
void mx4_reset(avr_t *avr) { avr->cycle = 0; }

static avr_t *make(void) { return avr_core_allocate(&mega1284p.core, sizeof(struct mcu_t)); }
avr_kind_t chip1284 = { .names = { "atmega1284p" }, .make = make };
