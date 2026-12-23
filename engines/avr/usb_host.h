/*
 * usb_host.h - the computer at the USB socket of a chip that speaks USB itself, such as the ATmega32U4.
 *
 * It gives the chip an address, looks for a pair of bulk endpoints (a serial port) and passes bytes on.
 * It says it is a terminal at 115200 baud. Keyboards and mice are set up too, but nobody listens to them.
 */
#ifndef USB_HOST_H
#define USB_HOST_H
#include "../../thirdparty/simavr/sim/sim_avr.h"

typedef struct {
    int     step, stage;                  /* which request, and what of it comes next */
    uint8_t data[256]; uint32_t got;      /* the answer of the chip */
    uint8_t in, out, in_size, out_size, wanted, held[64];
    int     holding;                      /* bytes in `held` that the chip did not take yet */
} usb_host_t;

/* Call it when the time it returned is over, in microseconds. next: a byte for the chip, or -1. */
uint32_t usb_host_run(usb_host_t *h, avr_t *core, int (*next)(void *of), void (*print)(void *of, uint8_t byte), void *of);
#endif
