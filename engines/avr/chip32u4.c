/*
 * chip32u4.c - the ATmega32U4 of simavr, without the parts that atmega.c brings itself.
 */
#include "../../thirdparty/simavr/sim/sim_avr.h"

#define SIM_MMCU     "atmega32u4"
#define SIM_CORENAME mega32u4
#define _AVR_IO_H_
#define __ASSEMBLER__
#include "../../thirdparty/simavr/sim/avr/iom32u4.h"
#include "../../thirdparty/simavr/sim/sim_megaxu4.h"

void atmega_parts(avr_t *avr);

void mxu4_init(avr_t *avr)
{
    struct mcu_t *m = (struct mcu_t *)avr;
    avr_ioport_init(avr, &m->portb);
    avr_ioport_init(avr, &m->portc);
    avr_ioport_init(avr, &m->portd);
    avr_ioport_init(avr, &m->porte);
    avr_ioport_init(avr, &m->portf);
    avr_eeprom_init(avr, &m->eeprom);
    avr_flash_init(avr, &m->selfprog);
    avr_watchdog_init(avr, &m->watchdog);
    avr_extint_init(avr, &m->extint);
    avr_acomp_init(avr, &m->acomp);
    avr_adc_init(avr, &m->adc);
    avr_usb_init(avr, &m->usb);
    atmega_parts(avr);
}
void mxu4_reset(avr_t *avr) { avr->cycle = 0; }

static avr_t *make(void) { return avr_core_allocate(&mega32u4.core, sizeof(struct mcu_t)); }
avr_kind_t chip32u4 = { .names = { "atmega32u4" }, .make = make };
