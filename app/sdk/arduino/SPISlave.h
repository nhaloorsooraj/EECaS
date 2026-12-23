/* SPISlave.h - the Pico as SPI slave, with the pins of SPI: GP16 gets the data, GP17 is the select pin, GP18 the clock, GP19 sends.
 * In mode 0 and 2 this SPI block needs its select pin to go high between two bytes, use mode 1 or 3 to send more in one go. */
#ifndef SPISlave_h
#define SPISlave_h
#include "SPI.h"

class SPISlaveClass {
public:
    SPISlaveClass(spi_inst_t *spi, int rx, int cs, int sck, int tx) : _spi(spi), _rx(rx), _cs(cs), _sck(sck), _tx(tx) {}
    void begin(SPISettings settings = SPISettings());
    void end();
    void onDataRecv(void (*handler)(uint8_t *data, size_t n)) { _receive = handler; }
    void onDataSent(void (*handler)()) { _sent = handler; }      /* time for the next setData() */
    void setData(const uint8_t *data, size_t n);                 /* the memory must stay as it is until it is sent */
    void interrupt();
private:
    void feed();
    spi_inst_t *_spi;
    int _rx, _cs, _sck, _tx;
    bool _on = false;
    const uint8_t *volatile _data = NULL;
    volatile size_t _left = 0;
    void (*_receive)(uint8_t *, size_t) = NULL;
    void (*_sent)() = NULL;
};

extern SPISlaveClass SPISlave, SPISlave1;
#endif
