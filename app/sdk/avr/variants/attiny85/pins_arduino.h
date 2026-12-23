/* Pins of an ATtiny85: 0 to 5 are PB0 to PB5. PB5 is the reset pin of a new chip. */
#ifndef Pins_Arduino_h
#define Pins_Arduino_h
#include <avr/pgmspace.h>

#define NUM_DIGITAL_PINS  6
#define NUM_ANALOG_INPUTS 4
#define analogInputToDigitalPin(p) ((p) == 0 ? 5 : (p) == 1 ? 2 : (p) == 2 ? 4 : (p) == 3 ? 3 : -1)
#define digitalPinHasPWM(p) ((p) == 0 || (p) == 1)
#define digitalPinToPCICR(p)    ((p) < 6 ? &GIMSK : (uint8_t *)0)
#define digitalPinToPCICRbit(p) 5
#define digitalPinToPCMSK(p)    ((p) < 6 ? &PCMSK : (uint8_t *)0)
#define digitalPinToPCMSKbit(p) (p)
#define digitalPinToInterrupt(p) ((p) == 2 ? 0 : NOT_AN_INTERRUPT)

/* As channels: PB5, PB2, PB4 and PB3 as numbers would mean something else to analogRead(). */
static const uint8_t A0 = 0x80, A1 = 0x81, A2 = 0x82, A3 = 0x83;
#define analogPinToChannel(p) ((p) & 0x7f)
#define LED_BUILTIN 1

#ifdef ARDUINO_MAIN
const uint16_t PROGMEM port_to_mode_PGM[] = { 0, 0, (uint16_t)&DDRB };
const uint16_t PROGMEM port_to_output_PGM[] = { 0, 0, (uint16_t)&PORTB };
const uint16_t PROGMEM port_to_input_PGM[] = { 0, 0, (uint16_t)&PINB };
const uint8_t PROGMEM digital_pin_to_port_PGM[] = { PB, PB, PB, PB, PB, PB };
const uint8_t PROGMEM digital_pin_to_bit_mask_PGM[] = { _BV(0), _BV(1), _BV(2), _BV(3), _BV(4), _BV(5) };
const uint8_t PROGMEM digital_pin_to_timer_PGM[] = { TIMER0A, TIMER0B, NOT_ON_TIMER, NOT_ON_TIMER, NOT_ON_TIMER, NOT_ON_TIMER };
#endif
#endif
