/* Serial1 and Serial2. The USB port is in usb_serial.cpp. */
#include "Arduino.h"
#include "hardware/irq.h"
#include <stdarg.h>

SerialUART Serial1(uart0, 0, 1), Serial2(uart1, 8, 9);

static void on_uart0() { Serial1.received(); }
static void on_uart1() { Serial2.received(); }

int HardwareSerial::printf(const char *format, ...)
{
    char text[256];
    va_list list;
    va_start(list, format);
    int n = vsnprintf(text, sizeof text, format, list);
    va_end(list);
    write((const uint8_t *)text, n < (int)sizeof text ? n : sizeof text - 1);
    return n;
}

void SerialUART::begin(unsigned long baud, uint16_t config)
{
    _in = _out = 0;
    uart_init(_uart, baud);
    uart_set_format(_uart, config >> 8, config & 15, (uart_parity_t)(config >> 4 & 3));
    gpio_set_function(_tx, GPIO_FUNC_UART);
    gpio_set_function(_rx, GPIO_FUNC_UART);
    gpio_pull_up(_rx);
    int irq = _uart == uart0 ? UART0_IRQ : UART1_IRQ;
    irq_set_exclusive_handler(irq, _uart == uart0 ? on_uart0 : on_uart1);
    irq_set_enabled(irq, true);
    uart_set_irq_enables(_uart, true, false);
    _on = true;
}

void SerialUART::end()
{
    if (!_on) return;
    int irq = _uart == uart0 ? UART0_IRQ : UART1_IRQ;
    irq_set_enabled(irq, false);
    irq_remove_handler(irq, _uart == uart0 ? on_uart0 : on_uart1);
    uart_deinit(_uart);
    _on = false;
}

void SerialUART::received()
{
    while (uart_is_readable(_uart)) {
        uint8_t c = (uint8_t)uart_get_hw(_uart)->dr;
        uint16_t next = (_in + 1) & (SIZE - 1);
        if (next == _out) continue;                 /* full: the byte is lost */
        _data[_in] = c;
        _in = next;
    }
}

int SerialUART::read()
{
    if (_in == _out) return -1;
    int c = _data[_out];
    _out = (_out + 1) & (SIZE - 1);
    return c;
}
