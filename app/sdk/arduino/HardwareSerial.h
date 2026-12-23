/* The serial ports: see Arduino.h. */
#ifndef HardwareSerial_h
#define HardwareSerial_h
#include "Stream.h"
#include "hardware/uart.h"

/* data bits, parity (0 none, 1 even, 2 odd), stop bits */
#define SERIAL_CONFIG(d, p, s) ((d) << 8 | (p) << 4 | (s))
#define SERIAL_7N1 SERIAL_CONFIG(7, 0, 1)
#define SERIAL_8N1 SERIAL_CONFIG(8, 0, 1)
#define SERIAL_7N2 SERIAL_CONFIG(7, 0, 2)
#define SERIAL_8N2 SERIAL_CONFIG(8, 0, 2)
#define SERIAL_7E1 SERIAL_CONFIG(7, 1, 1)
#define SERIAL_8E1 SERIAL_CONFIG(8, 1, 1)
#define SERIAL_8E2 SERIAL_CONFIG(8, 1, 2)
#define SERIAL_7O1 SERIAL_CONFIG(7, 2, 1)
#define SERIAL_8O1 SERIAL_CONFIG(8, 2, 1)
#define SERIAL_8O2 SERIAL_CONFIG(8, 2, 2)

class HardwareSerial : public Stream {
public:
    virtual void begin(unsigned long baud) = 0;
    virtual void begin(unsigned long baud, uint16_t config) = 0;
    virtual void end() = 0;
    virtual operator bool() = 0;
    int printf(const char *format, ...);
    using Print::write;
};

class SerialUSB : public HardwareSerial {
public:
    void begin(unsigned long = 115200) override {}
    void begin(unsigned long, uint16_t) override {}
    void end() override {}
    int available() override;
    int peek() override;
    int read() override;
    void flush() override;
    int availableForWrite() override;
    size_t write(uint8_t c) override { return write(&c, 1); }
    size_t write(const uint8_t *data, size_t n) override;
    operator bool() override;                      /* a terminal has the port open */
    using Print::write;
};

class SerialUART : public HardwareSerial {
public:
    SerialUART(uart_inst_t *uart, int tx, int rx) : _uart(uart), _tx(tx), _rx(rx) {}
    bool setTX(int pin) { _tx = pin; return true; }
    bool setRX(int pin) { _rx = pin; return true; }
    void begin(unsigned long baud = 115200) override { begin(baud, SERIAL_8N1); }
    void begin(unsigned long baud, uint16_t config) override;
    void end() override;
    int available() override { return (_in - _out) & (SIZE - 1); }
    int peek() override { return _in == _out ? -1 : _data[_out]; }
    int read() override;
    void flush() override { uart_tx_wait_blocking(_uart); }
    int availableForWrite() override { return uart_is_writable(_uart); }
    size_t write(uint8_t c) override { uart_putc_raw(_uart, (char)c); return 1; }
    operator bool() override { return _on; }
    using Print::write;
    void received();
private:
    enum { SIZE = 256 };
    uart_inst_t *_uart;
    int _tx, _rx;
    bool _on = false;
    uint8_t _data[SIZE];
    volatile uint16_t _in = 0, _out = 0;
};

extern SerialUSB Serial;
extern SerialUART Serial1, Serial2;
#endif
