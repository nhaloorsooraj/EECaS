/*
 * chip85.c - the ATtiny85 of simavr, without the parts that atmega.c brings itself.
 */
#include "../../thirdparty/simavr/sim/sim_avr.h"

#define SIM_VECTOR_SIZE 2
#define SIM_MMCU     "attiny85"
#define SIM_CORENAME tiny85
#define _AVR_IO_H_
#define __ASSEMBLER__
#include "../../thirdparty/simavr/sim/avr/iotn85.h"
#include "../../thirdparty/simavr/sim/sim_tinyx5.h"

void atmega_parts(avr_t *avr);

void tx5_init(avr_t *avr)
{
    struct mcu_t *m = (struct mcu_t *)avr;
    avr_ioport_init(avr, &m->portb);
    avr_eeprom_init(avr, &m->eeprom);
    avr_flash_init(avr, &m->selfprog);
    avr_watchdog_init(avr, &m->watchdog);
    avr_extint_init(avr, &m->extint);
    avr_acomp_init(avr, &m->acomp);
    avr_adc_init(avr, &m->adc);
    atmega_parts(avr);
}
void tx5_reset(avr_t *avr) { avr->cycle = 0; }

static avr_t *make(void) { return avr_core_allocate(&tiny85.core, sizeof(struct mcu_t)); }
avr_kind_t chip85 = { .names = { "attiny85" }, .make = make };
