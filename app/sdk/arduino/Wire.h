/* Wire.h - I2C for the Pico, as master or as slave. Wire is on GP4 (SDA) and GP5 (SCL), Wire1 on GP26 and GP27;
 * setSDA() and setSCL() before begin() choose others. */
#ifndef TwoWire_h
#define TwoWire_h
#include "Arduino.h"
#include "hardware/i2c.h"
#include <initializer_list>

#define WIRE_BUFFER 256
#define BUFFER_LENGTH WIRE_BUFFER
#define WIRE_HAS_END 1

class TwoWire : public Stream {
public:
    TwoWire(i2c_inst_t *i2c, int sda, int scl) : _i2c(i2c), _sda(sda), _scl(scl) {}
    bool setSDA(int pin) { _sda = pin; return true; }
    bool setSCL(int pin) { _scl = pin; return true; }
    void begin();
    void begin(int address);                             /* as slave */
    void end();
    void setClock(uint32_t hz);
    void setTimeout(uint32_t ms) { _timeout = ms; }

    void beginTransmission(int address) { _to = (uint8_t)address; _count = 0; }
    uint8_t endTransmission(bool stop = true);           /* 0 done, 2 nobody answers, 4 other */
    uint8_t requestFrom(int address, int count, int stop = 1);
    size_t write(uint8_t c) override;
    size_t write(const uint8_t *data, size_t n) override;
    size_t write(int n) { return write((uint8_t)n); }
    size_t write(unsigned int n) { return write((uint8_t)n); }
    size_t write(long n) { return write((uint8_t)n); }
    size_t write(unsigned long n) { return write((uint8_t)n); }
    int available() override { return _got - _at; }
    int read() override { return _at < _got ? _in[_at++] : -1; }
    int peek() override { return _at < _got ? _in[_at] : -1; }
    void flush() override {}
    void onReceive(void (*handler)(int)) { _receive = handler; }
    void onRequest(void (*handler)()) { _request = handler; }
    using Print::write;
    void interrupt();
private:
    void pins();
    void received();
    i2c_inst_t *_i2c;
    int _sda, _scl;
    uint32_t _hz = 100000, _timeout = 50;
    bool _on = false, _slave = false, _asked = false;
    uint8_t _to = 0, _out[WIRE_BUFFER], _in[WIRE_BUFFER];
    int _count = 0, _sent = 0, _got = 0, _at = 0;
    void (*_receive)(int) = NULL;
    void (*_request)() = NULL;
};

extern TwoWire Wire, Wire1;
#endif
