class_name AvrChips
## The AVR processors that can be emulated, for the compiler and for finding their pins. Their other half is engines/avr/chips.c.

## flash: bytes without the boot loader. boards: model -> [folder in sdk/avr/variants, what Arduino calls it], the first is that of a bare chip.
## ports: port -> the numbers of its pins 0 to 7, -1 for none. analog: pin -> channel. Pins that only measure have the number 40 + channel.
## led: the pin that the starting programs blink.
const ALL := {
	"atmega328p": { "title": "ATmega328P", "hz": 16000000, "flash": 32256, "ram": 2048, "led": 13, "boards": { "uno": ["standard", "AVR_UNO"], "nano": ["eightanaloginputs", "AVR_NANO"] },
		"ports": { "B": [8, 9, 10, 11, 12, 13, -1, -1], "C": [14, 15, 16, 17, 18, 19, -1, -1], "D": [0, 1, 2, 3, 4, 5, 6, 7] },
		"digital": 14, "analog": { 14: 0, 15: 1, 16: 2, 17: 3, 18: 4, 19: 5, 46: 6, 47: 7 }, "blink": ["B", 5], "usart": "0" },
	"atmega2560": { "title": "ATmega2560", "hz": 16000000, "flash": 253952, "ram": 8192, "led": 13, "boards": { "mega": ["mega", "AVR_MEGA2560"] },
		"ports": { "A": [22, 23, 24, 25, 26, 27, 28, 29], "B": [53, 52, 51, 50, 10, 11, 12, 13], "C": [37, 36, 35, 34, 33, 32, 31, 30], "D": [21, 20, 19, 18, 70, 71, 72, 38], "E": [0, 1, 73, 5, 2, 3, 74, 75],
			"F": [54, 55, 56, 57, 58, 59, 60, 61], "G": [41, 40, 39, 76, 77, 4, -1, -1], "H": [17, 16, 78, 6, 7, 8, 9, 79], "J": [15, 14, 80, 81, 82, 83, 84, 85], "K": [62, 63, 64, 65, 66, 67, 68, 69], "L": [49, 48, 47, 46, 45, 44, 43, 42] },
		"digital": 54, "analog": { 54: 0, 55: 1, 56: 2, 57: 3, 58: 4, 59: 5, 60: 6, 61: 7, 62: 8, 63: 9, 64: 10, 65: 11, 66: 12, 67: 13, 68: 14, 69: 15 }, "blink": ["B", 7], "usart": "0" },
	"atmega32u4": { "title": "ATmega32U4", "hz": 16000000, "flash": 28672, "ram": 2560, "led": 13, "boards": { "leonardo": ["leonardo", "AVR_LEONARDO"], "micro": ["micro", "AVR_MICRO"] },
		"ports": { "B": [17, 15, 16, 14, 8, 9, 10, 11], "C": [-1, -1, -1, -1, -1, -1, 5, 13], "D": [3, 2, 0, 1, 4, 24, 12, 6], "E": [-1, -1, 25, -1, -1, -1, 7, -1], "F": [23, 22, -1, -1, 21, 20, 19, 18] },
		"digital": 18, "analog": { 18: 7, 19: 6, 20: 5, 21: 4, 22: 1, 23: 0, 4: 8, 6: 9, 8: 10, 9: 11, 10: 12, 12: 13 }, "blink": ["C", 7], "usart": "1" },
	"atmega1284p": { "title": "ATmega1284P", "hz": 16000000, "flash": 131072, "ram": 16384, "led": 0, "boards": { "atmega1284p": ["atmega1284p", "AVR_ATMEGA1284P"] },
		"ports": { "A": [24, 25, 26, 27, 28, 29, 30, 31], "B": [0, 1, 2, 3, 4, 5, 6, 7], "C": [16, 17, 18, 19, 20, 21, 22, 23], "D": [8, 9, 10, 11, 12, 13, 14, 15] },
		"digital": 32, "analog": { 24: 0, 25: 1, 26: 2, 27: 3, 28: 4, 29: 5, 30: 6, 31: 7 }, "blink": ["B", 0], "usart": "0" },
	"attiny85": { "title": "ATtiny85", "hz": 8000000, "flash": 8192, "ram": 512, "led": 1, "boards": { "attiny85": ["attiny85", "AVR_ATTINY85"] },
		"ports": { "B": [0, 1, 2, 3, 4, 5, -1, -1] }, "digital": 6, "analog": { 5: 0, 2: 1, 4: 2, 3: 3 }, "blink": ["B", 1], "usart": "" },
}

const ARDUINO := """void setup() {
  Serial.begin(9600);
  pinMode(LED_BUILTIN, OUTPUT);
  pinMode(2, INPUT_PULLUP);
}

void loop() {
  digitalWrite(LED_BUILTIN, !digitalRead(LED_BUILTIN));
  Serial.print("button ");
  Serial.println(digitalRead(2));
  delay(250);
}
"""
## Without a serial port.
const ARDUINO_SMALL := """void setup() {
  pinMode(LED_BUILTIN, OUTPUT);
  pinMode(2, INPUT_PULLUP);
}

void loop() {
  digitalWrite(LED_BUILTIN, !digitalRead(LED_BUILTIN));
  delay(digitalRead(2) ? 250 : 50);     // faster while pin 2 is at GND
}
"""
const C := """#include <avr/io.h>
#include <stdio.h>
#include <util/delay.h>

static int uart_put(char c, FILE *f) {
    loop_until_bit_is_set(UCSR#A, UDRE#);
    UDR# = c;
    return 0;
}
static FILE uart = FDEV_SETUP_STREAM(uart_put, NULL, _FDEV_SETUP_WRITE);

int main(void) {
    UBRR# = F_CPU / 16 / 9600 - 1;    // 9600 baud{NOTE}
    UCSR#B = _BV(TXEN#);
    stdout = &uart;
    DDR{P} |= _BV(P{P}{B});                 // {LED}
    while (1) {
        PORT{P} ^= _BV(P{P}{B});
        printf("tick\\n");
        _delay_ms(250);
    }
}
"""
const C_SMALL := """#include <avr/io.h>
#include <util/delay.h>

int main(void) {
    DDR{P} |= _BV(P{P}{B});                 // {LED}
    while (1) {
        PORT{P} ^= _BV(P{P}{B});
        _delay_ms(250);
    }
}
"""
const ASM := """; Blinks {LED} and sends a dot each time, without any library
#include <avr/io.h>
    .global main
main:
    ldi  r16, 103                 ; 9600 baud{NOTE}
    sts  UBRR#L, r16
    ldi  r16, _BV(TXEN#)
    sts  UCSR#B, r16
    sbi  _SFR_IO_ADDR(DDR{P}), {B}
loop:
    sbi  _SFR_IO_ADDR(PIN{P}), {B}    ; writing 1 to PIN toggles the pin
    ldi  r16, '.'
    sts  UDR#, r16
    ldi  r18, 21                  ; about 250 ms
wait:
    sbiw r24, 1                   ; r24:r25 counts 65536 rounds of 4 clocks
    brne wait
    dec  r18
    brne wait
    rjmp loop
"""
const ASM_SMALL := """; Blinks {LED}, without any library
#include <avr/io.h>
    .global main
main:
    sbi  _SFR_IO_ADDR(DDR{P}), {B}
loop:
    sbi  _SFR_IO_ADDR(PIN{P}), {B}    ; writing 1 to PIN toggles the pin
    ldi  r18, 10                  ; about 330 ms
wait:
    sbiw r24, 1                   ; r24:r25 counts 65536 rounds of 4 clocks
    brne wait
    dec  r18
    brne wait
    rjmp loop
"""

## The program that the editor starts with.
static func template(chip: String, language: String) -> String:
	var c: Dictionary = ALL[chip]
	var small: bool = c.usart == ""
	var text: String = { "arduino": ARDUINO_SMALL if small else ARDUINO, "c": C_SMALL if small else C, "asm": ASM_SMALL if small else ASM }[language]
	var pin := "P%s%d" % c.blink
	if language != "arduino": text = text.replace("#include", "@include").replace("#", c.usart).replace("@include", "#include")
	return text.replace("{NOTE}", ", on pin D1: USB needs a library" if chip == "atmega32u4" else "").replace("{LED}", "D13, the LED on the board" if c.led == 13 else pin).replace("{P}", c.blink[0]).replace("{B}", str(c.blink[1]))

static func flags(chip: String, model: String) -> PackedStringArray:
	var c: Dictionary = ALL[chip]
	var out := PackedStringArray(["-mmcu=" + chip, "-DF_CPU=%dL" % c.hz, "-DARDUINO=10819", "-DARDUINO_ARCH_AVR", "-DARDUINO_" + _board(chip, model)[1]])
	if chip == "atmega32u4": out.append_array(["-DUSB_VID=0x2341", "-DUSB_PID=" + ("0x8037" if model == "micro" else "0x8036")])
	return out

static func variant(chip: String, model: String) -> String: return _board(chip, model)[0]
static func _board(chip: String, model: String) -> Array: return ALL[chip].boards.get(model, ALL[chip].boards.values()[0])

## The number of a pin from its name, -1: none. PD3 is that of the processor, D3 and A0 are those of Arduino. 40 and more on an ATmega328P only measure.
static func number_of(title: String, chip: String) -> int:
	var c: Dictionary = ALL[chip]
	var m := RegEx.create_from_string("(?i)(?<![A-Z0-9])P([A-L])([0-7])(?![0-9])").search(title)
	if m and c.ports.has(m.get_string(1).to_upper()): return c.ports[m.get_string(1).to_upper()][m.get_string(2).to_int()]
	m = RegEx.create_from_string("(?i)(?<![A-Z0-9])D(\\d+)(?![0-9])").search(title)
	if m and m.get_string(1).to_int() < c.digital: return m.get_string(1).to_int()
	m = RegEx.create_from_string("(?i)(?<![A-Z0-9])(ADC|A)(\\d+)(?![0-9])").search(title)
	if m:
		# A0 of the ATmega32U4 is its channel 7, and ADC0 its channel 0.
		var pins: Array = c.analog.keys()
		var n := m.get_string(2).to_int()
		if m.get_string(1).to_upper() == "ADC": return c.analog.find_key(n) if c.analog.find_key(n) != null else -1
		return pins[n] if n < pins.size() else -1
	return title.to_int() if title.is_valid_int() and title.to_int() < c.digital else -1
