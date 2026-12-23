/*
 * atmega.h - AVR chips: the ATmega328P of the Arduino Uno and Nano, and those in chips.c.
 *
 * It borrows the pins of an rp2040_t whose own processors stay off, so that all that api/ does with pins works for it too.
 * They have the numbers that Arduino gives them, see chips.c: D0 to D13 of an Uno are 0 to 13, A0 to A5 are 14 to 19.
 */
#ifndef ATMEGA_H
#define ATMEGA_H
#include "../rp2040/rp2040.h"

typedef struct atmega atmega_t;

bool  atmega_is_firmware(const char *path);                    /* an ELF for AVR, or an Intel HEX file */
bool  atmega_open(rp2040_t *pins, const char *path, const char *chip);       /* chip: a name from chips.c. If it is none, the file may tell */
void  atmega_close(rp2040_t *pins);
void  atmega_reset(rp2040_t *pins);
void  atmega_run(rp2040_t *pins, double until_us);             /* also ends when pins->yield is set */
void  atmega_type(rp2040_t *pins, uint8_t byte);               /* from the terminal */
void  atmega_analog(rp2040_t *pins, int channel, double volts); /* 0 to 15, below 0 = nothing connected */
void  atmega_pin_volts(rp2040_t *pins, int pin, double volts); /* the same, for whoever only knows the pin */
uint8_t atmega_peek(rp2040_t *pins, bool flash, uint32_t at);  /* for the debugger: nothing happens in the chip */
uint32_t atmega_registers(rp2040_t *pins, uint32_t *r);        /* r0 to r31 and SP; returns the PC */
int   atmega_level(rp2040_t *pins);                            /* how many interrupts are being served */
double atmega_quiet_until(rp2040_t *pins);                     /* us: no pin changes before that by itself. 0: unknown */
#endif
