/* Servo.h - hobby servos on any pins of the Pico. Pins that differ by 16, or are a pair like 2 and 3, share a PWM block; that is fine
 * here, because all servos have the same period. */
#ifndef Servo_h
#define Servo_h
#include "Arduino.h"
#include "hardware/clocks.h"
#include "hardware/pwm.h"

#define MIN_PULSE_WIDTH 544
#define MAX_PULSE_WIDTH 2400
#define DEFAULT_PULSE_WIDTH 1500
#define REFRESH_INTERVAL 20000

class Servo {
public:
    uint8_t attach(int pin, int min = MIN_PULSE_WIDTH, int max = MAX_PULSE_WIDTH)
    {
        _pin = pin; _min = min; _max = max;
        uint slice = pwm_gpio_to_slice_num(pin);
        pwm_set_clkdiv(slice, clock_get_hz(clk_sys) / 1e6f);          /* one step is 1 us */
        pwm_set_wrap(slice, REFRESH_INTERVAL - 1);
        writeMicroseconds(_us);
        pwm_set_enabled(slice, true);
        gpio_set_function(pin, GPIO_FUNC_PWM);
        return (uint8_t)pin;
    }
    void detach() { if (_pin >= 0) { gpio_init(_pin); gpio_set_dir(_pin, true); } _pin = -1; }
    void write(int value) { writeMicroseconds(value < MIN_PULSE_WIDTH ? map(constrain(value, 0, 180), 0, 180, _min, _max) : value); }
    void writeMicroseconds(int us) { _us = constrain(us, _min, _max); if (_pin >= 0) pwm_set_gpio_level(_pin, (uint16_t)_us); }
    int read() { return map(_us + 1, _min, _max, 0, 180); }
    int readMicroseconds() { return _us; }
    bool attached() { return _pin >= 0; }
private:
    int _pin = -1, _min = MIN_PULSE_WIDTH, _max = MAX_PULSE_WIDTH, _us = DEFAULT_PULSE_WIDTH;
};
#endif
