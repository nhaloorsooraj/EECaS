#include "Wire.h"
#include "hardware/irq.h"

TwoWire Wire(i2c0, 4, 5), Wire1(i2c1, 26, 27);

static void on_i2c0() { Wire.interrupt(); }
static void on_i2c1() { Wire1.interrupt(); }

void TwoWire::pins()
{
    for (int pin : { _sda, _scl }) { gpio_pull_up(pin); gpio_set_function(pin, GPIO_FUNC_I2C); }
}

void TwoWire::begin()
{
    if (_on) end();
    i2c_init(_i2c, _hz);
    pins();
    _on = true; _slave = false;
}

void TwoWire::begin(int address)
{
    if (_on) end();
    i2c_init(_i2c, _hz);
    i2c_set_slave_mode(_i2c, true, (uint8_t)address);
    _on = _slave = true;
    _got = _at = 0;
    i2c_get_hw(_i2c)->intr_mask = I2C_IC_INTR_MASK_M_RX_FULL_BITS | I2C_IC_INTR_MASK_M_RD_REQ_BITS | I2C_IC_INTR_MASK_M_TX_ABRT_BITS |
        I2C_IC_INTR_MASK_M_STOP_DET_BITS | I2C_IC_INTR_MASK_M_RESTART_DET_BITS;
    int irq = _i2c == i2c0 ? I2C0_IRQ : I2C1_IRQ;
    irq_set_exclusive_handler(irq, _i2c == i2c0 ? on_i2c0 : on_i2c1);
    irq_set_enabled(irq, true);
    pins();
}

void TwoWire::end()
{
    if (!_on) return;
    if (_slave) {
        int irq = _i2c == i2c0 ? I2C0_IRQ : I2C1_IRQ;
        irq_set_enabled(irq, false);
        irq_remove_handler(irq, _i2c == i2c0 ? on_i2c0 : on_i2c1);
    }
    i2c_deinit(_i2c);
    for (int pin : { _sda, _scl }) gpio_set_function(pin, GPIO_FUNC_NULL);
    _on = false;
}

void TwoWire::setClock(uint32_t hz) { _hz = hz; if (_on && !_slave) i2c_set_baudrate(_i2c, hz); }

uint8_t TwoWire::endTransmission(bool stop)
{
    if (!_on || _slave) return 4;
    uint32_t us = _timeout * 1000;
    int n = _count;
    _count = 0;
    if (!n) {                                          /* only looks if somebody is there: this I2C block cannot send an address alone */
        uint8_t dummy;
        return i2c_read_timeout_us(_i2c, _to, &dummy, 1, !stop, us) == 1 ? 0 : 2;
    }
    int done = i2c_write_timeout_us(_i2c, _to, _out, n, !stop, us);
    return done == n ? 0 : done == PICO_ERROR_TIMEOUT ? 4 : done > 0 ? 3 : 2;
}

uint8_t TwoWire::requestFrom(int address, int count, int stop)
{
    _got = _at = 0;
    if (!_on || _slave || count <= 0) return 0;
    if (count > WIRE_BUFFER) count = WIRE_BUFFER;
    int n = i2c_read_timeout_us(_i2c, (uint8_t)address, _in, count, !stop, _timeout * 1000);
    _got = n > 0 ? n : 0;
    return (uint8_t)_got;
}

size_t TwoWire::write(uint8_t c) { if (_count == WIRE_BUFFER) return 0; _out[_count++] = c; return 1; }
size_t TwoWire::write(const uint8_t *data, size_t n) { size_t k = 0; while (k < n && write(data[k])) k++; return k; }

/* ---------------- slave --------------------------------------------------- */
void TwoWire::received()
{
    if (_got && _receive) { _at = 0; _receive(_got); }
    _got = _at = 0;
}

void TwoWire::interrupt()
{
    i2c_hw_t *hw = i2c_get_hw(_i2c);
    uint32_t why = hw->intr_stat;
    if (why & I2C_IC_INTR_STAT_R_TX_ABRT_BITS) (void)hw->clr_tx_abrt;
    while (hw->rxflr) { uint8_t c = (uint8_t)hw->data_cmd; if (_got < WIRE_BUFFER) _in[_got++] = c; }
    if (why & (I2C_IC_INTR_STAT_R_STOP_DET_BITS | I2C_IC_INTR_STAT_R_RESTART_DET_BITS)) {
        (void)hw->clr_stop_det; (void)hw->clr_restart_det;
        received();
        _asked = false;
    }
    if (why & I2C_IC_INTR_STAT_R_RD_REQ_BITS) {
        (void)hw->clr_rd_req;
        if (!_asked) { received(); _asked = true; _count = _sent = 0; if (_request) _request(); }
        hw->data_cmd = _sent < _count ? _out[_sent++] : 0xff;
    }
}
