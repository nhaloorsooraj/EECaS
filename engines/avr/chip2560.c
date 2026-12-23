/*
 * chip2560.c - the ATmega2560 of simavr, without the parts that atmega.c brings itself.
 */
#include "../../thirdparty/simavr/sim/sim_avr.h"

#include "../../thirdparty/simavr/sim/sim_mega2560.h"

void atmega_parts(avr_t *avr);

void m2560_init(avr_t *avr)
{
    struct mcu_t *m = (struct mcu_t *)avr;
    avr_ioport_init(avr, &m->porta);
    avr_ioport_init(avr, &m->portb);
    avr_ioport_init(avr, &m->portc);
    avr_ioport_init(avr, &m->portd);
    avr_ioport_init(avr, &m->porte);
    avr_ioport_init(avr, &m->portf);
    avr_ioport_init(avr, &m->portg);
    avr_ioport_init(avr, &m->porth);
    avr_ioport_init(avr, &m->portj);
    avr_ioport_init(avr, &m->portk);
    avr_ioport_init(avr, &m->portl);
    avr_eeprom_init(avr, &m->eeprom);
    avr_flash_init(avr, &m->selfprog);
    avr_watchdog_init(avr, &m->watchdog);
    avr_extint_init(avr, &m->extint);
    avr_acomp_init(avr, &m->acomp);
    avr_adc_init(avr, &m->adc);
    atmega_parts(avr);
}
void m2560_reset(avr_t *avr) { avr->cycle = 0; }

static avr_t *make(void) { return avr_core_allocate(&mcu_mega2560.core, sizeof(struct mcu_t)); }
avr_kind_t chip2560 = { .names = { "atmega2560" }, .make = make };
