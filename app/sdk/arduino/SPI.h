/* SPI.h - SPI for the Pico as master. SPI is on GP16 (MISO), GP18 (SCK) and GP19 (MOSI), SPI1 on GP12, GP14 and GP15.
 * The sketch sets the select pin itself, as on every Arduino. For a slave see SPISlave.h. */
#ifndef _SPI_H_INCLUDED
#define _SPI_H_INCLUDED
#include "Arduino.h"
#include "hardware/spi.h"
#include <initializer_list>

#define SPI_MODE0 0
#define SPI_MODE1 1
#define SPI_MODE2 2
#define SPI_MODE3 3
#define SPI_HAS_TRANSACTION 1
#define SPI_CLOCK_DIV2 8000000
#define SPI_CLOCK_DIV4 4000000
#define SPI_CLOCK_DIV8 2000000
#define SPI_CLOCK_DIV16 1000000
#define SPI_CLOCK_DIV32 500000
#define SPI_CLOCK_DIV64 250000
#define SPI_CLOCK_DIV128 125000

struct SPISettings {
    SPISettings(uint32_t hz = 4000000, uint8_t order = MSBFIRST, uint8_t mode = SPI_MODE0) : hz(hz), order(order), mode(mode) {}
    uint32_t hz;
    uint8_t order, mode;
};

class SPIClass {
public:
    SPIClass(spi_inst_t *spi, int rx, int sck, int tx) : _spi(spi), _rx(rx), _sck(sck), _tx(tx) {}
    bool setRX(int pin) { _rx = pin; return true; }
    bool setMISO(int pin) { return setRX(pin); }
    bool setSCK(int pin) { _sck = pin; return true; }
    bool setTX(int pin) { _tx = pin; return true; }
    bool setMOSI(int pin) { return setTX(pin); }
    void begin();
    void end();
    void beginTransaction(SPISettings settings);
    void endTransaction() {}
    uint8_t transfer(uint8_t v);
    uint16_t transfer16(uint16_t v);
    void transfer(void *data, size_t n) { uint8_t *b = (uint8_t *)data; while (n--) { *b = transfer(*b); b++; } }
    void setBitOrder(uint8_t order) { _now.order = order; }
    void setDataMode(uint8_t mode) { _now.mode = mode; beginTransaction(_now); }
    void setClockDivider(uint32_t hz) { _now.hz = hz; beginTransaction(_now); }
private:
    spi_inst_t *_spi;
    int _rx, _sck, _tx;
    SPISettings _now;
};

extern SPIClass SPI, SPI1;
#endif
