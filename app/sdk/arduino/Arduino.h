/* Arduino.h - the Arduino functions for the Raspberry Pi Pico, on top of the Pico SDK.
 *
 * Pins are numbered as on the Pico: 0 to 28. Serial is the USB port, Serial1 is UART0 on GP0 (TX) and GP1 (RX), Serial2 is
 * UART1 on GP8 and GP9. Wire is I2C0 on GP4 (SDA) and GP5 (SCL), SPI is SPI0 on GP16 to GP19. setup1() and loop1() run on
 * the second core. Print, Stream and String come from the Arduino core for AVR (LGPL 2.1 or later). */
#ifndef Arduino_h
#define Arduino_h
#include <stdint.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include "pico/stdlib.h"
#include "avr/pgmspace.h"
#include "binary.h"

#define HIGH 1
#define LOW  0
enum { INPUT = 0, OUTPUT = 1, INPUT_PULLUP = 2, INPUT_PULLDOWN = 3 };
enum { CHANGE = 1, FALLING = 2, RISING = 3 };
#define LED_BUILTIN 25
#define NUM_DIGITAL_PINS 30
#define NUM_ANALOG_INPUTS 4
#define A0 26
#define A1 27
#define A2 28
#define A3 29
#define SDA 4
#define SCL 5
#define SS 17
#define MOSI 19
#define MISO 16
#define SCK 18
#define PI 3.1415926535897932384626433832795
#define HALF_PI 1.5707963267948966192313216916398
#define TWO_PI 6.283185307179586476925286766559
#define DEG_TO_RAD 0.017453292519943295769236907684886
#define RAD_TO_DEG 57.295779513082320876798154814105
#define EULER 2.718281828459045235360287471352
#define LSBFIRST 0
#define MSBFIRST 1
#define DEFAULT 1
#define F_CPU 125000000L

typedef bool boolean;
typedef uint8_t byte;
typedef uint16_t word;

#define constrain(x, lo, hi) ((x) < (lo) ? (lo) : ((x) > (hi) ? (hi) : (x)))
#define radians(deg) ((deg) * DEG_TO_RAD)
#define degrees(rad) ((rad) * RAD_TO_DEG)
#define sq(x) ((x) * (x))
#define lowByte(w) ((uint8_t)((w) & 0xff))
#define highByte(w) ((uint8_t)((w) >> 8))
#define bitRead(value, bit) (((value) >> (bit)) & 1)
#define bitSet(value, bit) ((value) |= (1UL << (bit)))
#define bitClear(value, bit) ((value) &= ~(1UL << (bit)))
#define bitToggle(value, bit) ((value) ^= (1UL << (bit)))
#define bitWrite(value, bit, b) ((b) ? bitSet(value, bit) : bitClear(value, bit))
#ifndef _BV
#define _BV(b) (1UL << (b))
#endif
#define bit(b) (1UL << (b))
#define digitalPinToInterrupt(p) (p)
#define NOT_AN_INTERRUPT -1
#define analogInputToDigitalPin(p) ((p) + 26)
#define clockCyclesPerMicrosecond() (F_CPU / 1000000L)
#define interrupts() __asm volatile("cpsie i")
#define noInterrupts() __asm volatile("cpsid i")

#ifdef __cplusplus
extern "C" {
#endif
void pinMode(int pin, int mode);
void digitalWrite(int pin, int value);
int  digitalRead(int pin);
int  analogRead(int pin);                 /* 0 to 1023, see analogReadResolution() */
void analogReadResolution(int bits);
void analogReference(int mode);           /* there is only one */
void analogWrite(int pin, int value);     /* 0 to 255, see analogWriteResolution() */
void analogWriteFreq(unsigned long hz);
void analogWriteResolution(int bits);
void delay(unsigned long ms);
void delayMicroseconds(unsigned int us);
unsigned long millis(void);
unsigned long micros(void);
void yield(void);
void detachInterrupt(int pin);
uint8_t shiftIn(int data, int clock, int order);
void shiftOut(int data, int clock, int order, uint8_t value);
char *dtostrf(double value, signed char width, unsigned char digits, char *text);
#define ltoa  itoa
#define ultoa utoa
void setup(void);
void loop(void);
#ifdef __cplusplus
}

#include "WCharacter.h"
#include "WString.h"
#include "Print.h"
#include "Stream.h"

template <class A, class B> auto min(A a, B b) -> decltype(a < b ? a : b) { return a < b ? a : b; }
template <class A, class B> auto max(A a, B b) -> decltype(a < b ? a : b) { return a > b ? a : b; }
#ifdef abs
#undef abs
#endif
template <class A> A abs(A a) { return a < 0 ? -a : a; }

void attachInterrupt(int pin, void (*handler)(void), int mode);
void attachInterruptParam(int pin, void (*handler)(void *), int mode, void *param);
void tone(int pin, unsigned int hz, unsigned long ms = 0);
void noTone(int pin);
unsigned long pulseIn(int pin, int level, unsigned long timeout = 1000000);
unsigned long pulseInLong(int pin, int level, unsigned long timeout = 1000000);
long random(long max);
long random(long min, long max);
void randomSeed(unsigned long seed);
long map(long x, long in_min, long in_max, long out_min, long out_max);
void setup1(void) __attribute__((weak));
void loop1(void) __attribute__((weak));

#include "HardwareSerial.h"
#endif
#endif
