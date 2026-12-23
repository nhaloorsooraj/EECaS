/*
 * chips.h - what differs between the AVR chips: their pins, and where atmega.c finds the registers of its parts.
 *
 * A pin has the number that Arduino gives it. Pins that the Arduino boards do not bring out follow after those.
 */
#ifndef CHIPS_H
#define CHIPS_H
#include <stdbool.h>
#include <stdint.h>

#define AVR_PORTS  11
#define AVR_TIMERS 6
#define AVR_USARTS 4
#define AVR_ANALOG 16

enum { TIMER_8, TIMER_16, TIMER_FAST, TIMER_TINY };         /* FAST: timer 4 of the ATmega32U4. TINY: timer 1 of the ATtiny85 */
enum { ON_A, ON_B, ON_C, ON_OVERFLOW, ON_CAPTURE, TIMER_EVENTS };

typedef struct {
    uint8_t  kind;
    bool     async;                                         /* the prescaler of timer 2 */
    uint16_t a, b, count, ocr[3], top, icr, flags, mask;    /* registers, the low byte of wide ones. top: OCR4C, OCR1C */
    uint8_t  bit[TIMER_EVENTS], vector[TIMER_EVENTS];       /* in `flags` and `mask`. vector 0: does not exist */
    int8_t   out[3], clock, capture;                        /* pins, -1: none */
} chip_timer_t;

typedef struct { uint16_t base; uint8_t rx, empty, tx; int8_t rx_pin, tx_pin; } chip_usart_t;       /* base: UCSRnA. Then the vectors */

typedef struct {
    const char  *name;
    uint32_t     ps;                                        /* of one cycle */
    struct { char name; uint16_t at; int8_t pin[8]; } port[AVR_PORTS];                               /* at: PINx, then DDRx and PORTx */
    chip_timer_t timer[AVR_TIMERS];
    int          timers;
    chip_usart_t usart[AVR_USARTS];
    int          usarts;                                    /* the first is the one that the board's USB chip is on, if there is no `usb` */
    struct { uint8_t vector; int8_t ss, mosi, miso, sck; } spi;                                     /* vector 0: there is none */
    struct { uint8_t vector; int8_t sda, scl; } twi;
    int8_t       analog[AVR_ANALOG];                        /* channel -> pin, -1: none, or one that only measures */
    int8_t       compare[2];                                /* AIN0, AIN1 */
    uint16_t     clock, pull, sleep;                        /* CLKPR, and the registers with PUD and with the kind of sleep */
    uint8_t      pull_bit, sleep_bit;
    bool         usb;
} chip_info_t;

const chip_info_t *chip_info(const char *name);              /* NULL if there is none of that name */
#endif
