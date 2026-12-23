#include "SPISlave.h"
#include "hardware/irq.h"
#include "hardware/sync.h"

SPIClass SPI(spi0, 16, 18, 19), SPI1(spi1, 12, 14, 15);
SPISlaveClass SPISlave(spi0, 16, 17, 18, 19), SPISlave1(spi1, 12, 13, 14, 15);

static uint8_t turned(uint8_t v) { uint8_t r = 0; for (int i = 0; i < 8; i++) r = (uint8_t)(r << 1 | (v >> i & 1)); return r; }

void SPIClass::begin()
{
    spi_init(_spi, _now.hz);
    for (int pin : { _rx, _sck, _tx }) gpio_set_function(pin, GPIO_FUNC_SPI);
    beginTransaction(_now);
}
void SPIClass::end() { spi_deinit(_spi); for (int pin : { _rx, _sck, _tx }) gpio_set_function(pin, GPIO_FUNC_SIO); }

void SPIClass::beginTransaction(SPISettings s)
{
    _now = s;
    spi_set_baudrate(_spi, s.hz);
    spi_set_format(_spi, 8, (spi_cpol_t)(s.mode >> 1), (spi_cpha_t)(s.mode & 1), SPI_MSB_FIRST);
}

uint8_t SPIClass::transfer(uint8_t v)
{
    uint8_t in;
    if (_now.order == LSBFIRST) v = turned(v);
    spi_write_read_blocking(_spi, &v, &in, 1);
    return _now.order == LSBFIRST ? turned(in) : in;
}

uint16_t SPIClass::transfer16(uint16_t v)
{
    if (_now.order == LSBFIRST) { uint8_t low = transfer((uint8_t)v); return (uint16_t)(transfer((uint8_t)(v >> 8)) << 8 | low); }
    uint8_t high = transfer((uint8_t)(v >> 8));
    return (uint16_t)(high << 8 | transfer((uint8_t)v));
}

/* ---------------- slave --------------------------------------------------- */
static void on_spi0() { SPISlave.interrupt(); }
static void on_spi1() { SPISlave1.interrupt(); }

void SPISlaveClass::begin(SPISettings s)
{
    int irq = _spi == spi0 ? SPI0_IRQ : SPI1_IRQ;
    spi_init(_spi, s.hz);
    spi_set_slave(_spi, true);
    spi_set_format(_spi, 8, (spi_cpol_t)(s.mode >> 1), (spi_cpha_t)(s.mode & 1), SPI_MSB_FIRST);
    for (int pin : { _rx, _cs, _sck, _tx }) gpio_set_function(pin, GPIO_FUNC_SPI);
    irq_set_exclusive_handler(irq, _spi == spi0 ? on_spi0 : on_spi1);
    _on = true;
    feed();
    spi_get_hw(_spi)->imsc = SPI_SSPIMSC_RXIM_BITS | SPI_SSPIMSC_RTIM_BITS;
    irq_set_enabled(irq, true);
}

void SPISlaveClass::end()
{
    if (!_on) return;
    _on = false;
    int irq = _spi == spi0 ? SPI0_IRQ : SPI1_IRQ;
    irq_set_enabled(irq, false);
    irq_remove_handler(irq, _spi == spi0 ? on_spi0 : on_spi1);
    spi_deinit(_spi);
}

void SPISlaveClass::setData(const uint8_t *data, size_t n)
{
    uint32_t was = save_and_disable_interrupts();
    _data = data; _left = n;
    feed();
    restore_interrupts(was);
}

void SPISlaveClass::feed()
{
    while (_on && _left && spi_is_writable(_spi)) {
        spi_get_hw(_spi)->dr = *_data; _data = _data + 1; _left = _left - 1;
        if (!_left && _sent) { _sent(); return; }
    }
}

void SPISlaveClass::interrupt()
{
    uint8_t in[8];
    size_t n = 0;
    while (n < sizeof in && spi_is_readable(_spi)) in[n++] = (uint8_t)spi_get_hw(_spi)->dr;
    spi_get_hw(_spi)->icr = SPI_SSPICR_RTIC_BITS;
    if (n && _receive) _receive(in, n);
    feed();
}
