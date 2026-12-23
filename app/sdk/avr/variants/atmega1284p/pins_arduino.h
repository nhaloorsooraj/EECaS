/* Pins of an ATmega1284P, numbered as most Arduino cores for it do: 0 to 7 are PB0 to PB7, then PD, PC and PA. A0 is PA0. */
#ifndef Pins_Arduino_h
#define Pins_Arduino_h
#include <avr/pgmspace.h>

#define NUM_DIGITAL_PINS  32
#define NUM_ANALOG_INPUTS 8
#define analogInputToDigitalPin(p) ((p) < 8 ? (p) + 24 : -1)
#define digitalPinHasPWM(p) ((p) == 3 || (p) == 4 || (p) == 6 || (p) == 7 || ((p) >= 12 && (p) <= 15))
#define digitalPinToPCICR(p)    ((p) < 32 ? &PCICR : (uint8_t *)0)
#define digitalPinToPCICRbit(p) ((p) < 8 ? 1 : (p) < 16 ? 3 : (p) < 24 ? 2 : 0)
#define digitalPinToPCMSK(p)    ((p) < 8 ? &PCMSK1 : (p) < 16 ? &PCMSK3 : (p) < 24 ? &PCMSK2 : &PCMSK0)
#define digitalPinToPCMSKbit(p) ((p) & 7)
#define digitalPinToInterrupt(p) ((p) == 10 ? 0 : (p) == 11 ? 1 : (p) == 2 ? 2 : NOT_AN_INTERRUPT)

#define LED_BUILTIN 0
static const uint8_t SS = 4, MOSI = 5, MISO = 6, SCK = 7, SCL = 16, SDA = 17;
static const uint8_t A0 = 24, A1 = 25, A2 = 26, A3 = 27, A4 = 28, A5 = 29, A6 = 30, A7 = 31;

#ifdef ARDUINO_MAIN
const uint16_t PROGMEM port_to_mode_PGM[] = { 0, (uint16_t)&DDRA, (uint16_t)&DDRB, (uint16_t)&DDRC, (uint16_t)&DDRD };
const uint16_t PROGMEM port_to_output_PGM[] = { 0, (uint16_t)&PORTA, (uint16_t)&PORTB, (uint16_t)&PORTC, (uint16_t)&PORTD };
const uint16_t PROGMEM port_to_input_PGM[] = { 0, (uint16_t)&PINA, (uint16_t)&PINB, (uint16_t)&PINC, (uint16_t)&PIND };
const uint8_t PROGMEM digital_pin_to_port_PGM[] = {
    PB, PB, PB, PB, PB, PB, PB, PB,
    PD, PD, PD, PD, PD, PD, PD, PD,
    PC, PC, PC, PC, PC, PC, PC, PC,
    PA, PA, PA, PA, PA, PA, PA, PA
};
const uint8_t PROGMEM digital_pin_to_bit_mask_PGM[] = {
    _BV(0), _BV(1), _BV(2), _BV(3), _BV(4), _BV(5), _BV(6), _BV(7),
    _BV(0), _BV(1), _BV(2), _BV(3), _BV(4), _BV(5), _BV(6), _BV(7),
    _BV(0), _BV(1), _BV(2), _BV(3), _BV(4), _BV(5), _BV(6), _BV(7),
    _BV(0), _BV(1), _BV(2), _BV(3), _BV(4), _BV(5), _BV(6), _BV(7)
};
const uint8_t PROGMEM digital_pin_to_timer_PGM[] = {
    NOT_ON_TIMER, NOT_ON_TIMER, NOT_ON_TIMER, TIMER0A, TIMER0B, NOT_ON_TIMER, TIMER3A, TIMER3B,
    NOT_ON_TIMER, NOT_ON_TIMER, NOT_ON_TIMER, NOT_ON_TIMER, TIMER1B, TIMER1A, TIMER2B, TIMER2A,
    NOT_ON_TIMER, NOT_ON_TIMER, NOT_ON_TIMER, NOT_ON_TIMER, NOT_ON_TIMER, NOT_ON_TIMER, NOT_ON_TIMER, NOT_ON_TIMER,
    NOT_ON_TIMER, NOT_ON_TIMER, NOT_ON_TIMER, NOT_ON_TIMER, NOT_ON_TIMER, NOT_ON_TIMER, NOT_ON_TIMER, NOT_ON_TIMER
};
#endif

#define SERIAL_PORT_MONITOR Serial
#define SERIAL_PORT_HARDWARE Serial
#define SERIAL_PORT_HARDWARE1 Serial1
#define SERIAL_PORT_HARDWARE_OPEN Serial1
#endif
