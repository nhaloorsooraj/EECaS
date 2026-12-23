/* The functions of Arduino.h, and main(). */
#include "Arduino.h"
#include "hardware/adc.h"
#include "hardware/clocks.h"
#include "hardware/irq.h"
#include "hardware/pwm.h"
#include "hardware/sync.h"
#include "pico/multicore.h"

void usb_serial_begin();

/* ---------------- pins ---------------------------------------------------- */
void pinMode(int pin, int mode)
{
    gpio_init(pin);
    gpio_set_dir(pin, mode == OUTPUT);
    gpio_set_pulls(pin, mode == INPUT_PULLUP, mode == INPUT_PULLDOWN);
}

void digitalWrite(int pin, int value)
{
    if (gpio_get_function(pin) != GPIO_FUNC_SIO) { gpio_init(pin); gpio_put(pin, value != 0); gpio_set_dir(pin, true); }
    gpio_put(pin, value != 0);
}

int digitalRead(int pin) { return gpio_get(pin) ? HIGH : LOW; }

static int read_bits = 10, write_bits = 8;
static unsigned long write_hz = 1000;

void analogReadResolution(int bits) { read_bits = bits; }
void analogReference(int) {}
int analogRead(int pin)
{
    static bool on;
    if (!on) { adc_init(); on = true; }
    if (pin >= 26) pin -= 26;
    if (pin < 0 || pin > 3) return 0;
    adc_gpio_init(26 + pin);
    adc_select_input(pin);
    int v = adc_read();
    return read_bits < 12 ? v >> (12 - read_bits) : v << (read_bits - 12);
}

void analogWriteFreq(unsigned long hz) { write_hz = hz ? hz : 1; }
void analogWriteResolution(int bits) { write_bits = bits; }

/* PWM with this frequency: returns the number of steps of one period. */
static uint32_t pwm_start(int pin, float hz)
{
    float ticks = clock_get_hz(clk_sys) / hz, div = 1;
    while (ticks / div > 65535 && div < 255) div += 1;
    uint32_t steps = (uint32_t)(ticks / div);
    if (steps < 2) steps = 2;
    if (steps > 65535) steps = 65535;
    uint slice = pwm_gpio_to_slice_num(pin);
    pwm_set_clkdiv(slice, div);
    pwm_set_wrap(slice, (uint16_t)(steps - 1));
    pwm_set_enabled(slice, true);
    return steps;
}

void analogWrite(int pin, int value)
{
    int top = (1 << write_bits) - 1;
    uint32_t steps = pwm_start(pin, write_hz);
    pwm_set_gpio_level(pin, (uint16_t)(value <= 0 ? 0 : value >= top ? steps : (uint64_t)steps * value / top));
    gpio_set_function(pin, GPIO_FUNC_PWM);
}

static int tone_pin = -1;
static alarm_id_t tone_end;
static int64_t on_tone_end(alarm_id_t, void *) { tone_end = 0; noTone(tone_pin); return 0; }

void tone(int pin, unsigned int hz, unsigned long ms)
{
    if (tone_end) { cancel_alarm(tone_end); tone_end = 0; }
    if (!hz) return noTone(pin);
    uint32_t steps = pwm_start(pin, hz);
    pwm_set_gpio_level(pin, (uint16_t)(steps / 2));
    gpio_set_function(pin, GPIO_FUNC_PWM);
    tone_pin = pin;
    if (ms) tone_end = add_alarm_in_ms(ms, on_tone_end, NULL, true);
}

void noTone(int pin)
{
    if (pin < 0) return;
    gpio_init(pin);
    gpio_set_dir(pin, true);
}

unsigned long pulseIn(int pin, int level, unsigned long timeout)
{
    uint32_t begun = time_us_32(), from;
    while (gpio_get(pin) == (bool)level) if (time_us_32() - begun > timeout) return 0;
    while (gpio_get(pin) != (bool)level) if (time_us_32() - begun > timeout) return 0;
    from = time_us_32();
    while (gpio_get(pin) == (bool)level) if (time_us_32() - begun > timeout) return 0;
    return time_us_32() - from;
}
unsigned long pulseInLong(int pin, int level, unsigned long timeout) { return pulseIn(pin, level, timeout); }

uint8_t shiftIn(int data, int clock, int order)
{
    uint8_t v = 0;
    for (int i = 0; i < 8; i++) {
        digitalWrite(clock, HIGH);
        v |= (uint8_t)(digitalRead(data) << (order == LSBFIRST ? i : 7 - i));
        digitalWrite(clock, LOW);
    }
    return v;
}
void shiftOut(int data, int clock, int order, uint8_t v)
{
    for (int i = 0; i < 8; i++) {
        digitalWrite(data, v >> (order == LSBFIRST ? i : 7 - i) & 1);
        digitalWrite(clock, HIGH);
        digitalWrite(clock, LOW);
    }
}

/* ---------------- interrupts ---------------------------------------------- */
static struct { void (*plain)(void); void (*with)(void *); void *param; } handlers[30];

static void on_pin(uint pin, uint32_t)
{
    if (handlers[pin].plain) handlers[pin].plain();
    else if (handlers[pin].with) handlers[pin].with(handlers[pin].param);
}

static void watch(int pin, int mode)
{
    uint32_t events = mode == RISING ? GPIO_IRQ_EDGE_RISE : mode == FALLING ? GPIO_IRQ_EDGE_FALL : mode == CHANGE ? GPIO_IRQ_EDGE_RISE | GPIO_IRQ_EDGE_FALL
        : mode == LOW ? GPIO_IRQ_LEVEL_LOW : GPIO_IRQ_LEVEL_HIGH;
    gpio_set_irq_enabled_with_callback(pin, events, true, on_pin);
}

void attachInterrupt(int pin, void (*handler)(void), int mode) { detachInterrupt(pin); handlers[pin] = { handler, NULL, NULL }; watch(pin, mode); }
void attachInterruptParam(int pin, void (*handler)(void *), int mode, void *param) { detachInterrupt(pin); handlers[pin] = { NULL, handler, param }; watch(pin, mode); }
void detachInterrupt(int pin) { gpio_set_irq_enabled(pin, 15, false); handlers[pin] = {}; }

/* ---------------- time and numbers ---------------------------------------- */
void delay(unsigned long ms) { sleep_ms(ms); }
void delayMicroseconds(unsigned int us) { busy_wait_us_32(us); }
unsigned long millis(void) { return (unsigned long)(time_us_64() / 1000); }
unsigned long micros(void) { return (unsigned long)time_us_64(); }
void yield(void) { tight_loop_contents(); }
void randomSeed(unsigned long seed) { if (seed) srand(seed); }
long random(long max) { return max > 0 ? rand() % max : 0; }
long random(long min, long max) { return max > min ? min + random(max - min) : min; }
long map(long x, long a, long b, long c, long d) { return (x - a) * (d - c) / (b - a) + c; }
char *dtostrf(double value, signed char width, unsigned char digits, char *text) { sprintf(text, "%*.*f", width, digits, value); return text; }

/* ---------------- program ------------------------------------------------- */
static void second_core()
{
    multicore_lockout_victim_init();                /* EEPROM.commit() stops it for a moment */
    if (setup1) setup1();
    for (;;) if (loop1) loop1(); else __wfe();
}

int main(void)
{
    usb_serial_begin();
    if (setup1 || loop1) multicore_launch_core1(second_core);
    multicore_lockout_victim_init();
    setup();
    for (;;) loop();
}
