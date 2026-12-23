/* Serial: the USB port of the Pico as a serial port, with TinyUSB. */
#include "Arduino.h"
#include "tusb.h"
#include "hardware/irq.h"
#include "hardware/regs/m0plus.h"
#include "pico/bootrom.h"
#include "pico/mutex.h"
#include "pico/stdio/driver.h"

SerialUSB Serial;

/* === CONTROL KNOBS === */
#define TASK_US       1000
#define WAIT_US       500000        /* for a terminal that does not read */
#define FIND_US       1000000       /* the PC finds the port in this time after the start */

static uint8_t task_irq;
static repeating_timer_t timer;

/* What is printed before the PC listens: TinyUSB would forget it when the PC finds the port. */
static uint8_t early[CFG_TUD_CDC_TX_BUFSIZE];
static volatile size_t early_count;
static volatile bool opened;

static void run_task()
{
    tud_task();
    if (opened || !tud_cdc_connected()) return;
    tud_cdc_write(early, early_count);
    tud_cdc_write_flush();
    opened = true;
}
static bool on_timer(repeating_timer_t *) { irq_set_pending(task_irq); return true; }

/* No USB work in between. irq_set_enabled() would forget a waiting interrupt. */
struct Quiet {
    Quiet() { irq_set_enabled(task_irq, false); }
    ~Quiet() { *(io_rw_32 *)(PPB_BASE + M0PLUS_NVIC_ISER_OFFSET) = 1u << task_irq; }
};

static void out(const char *text, int n) { Serial.write((const uint8_t *)text, n); }
static int in(char *text, int n)
{
    int k = 0;
    while (k < n && Serial.available()) text[k++] = (char)Serial.read();
    return k ? k : PICO_ERROR_NO_DATA;
}
static stdio_driver_t driver;                       /* printf() goes to the same place */

void usb_serial_begin()
{
    task_irq = (uint8_t)user_irq_claim_unused(true);
    irq_set_exclusive_handler(task_irq, run_task);
    irq_set_priority(task_irq, PICO_LOWEST_IRQ_PRIORITY);
    tusb_init();
    irq_set_enabled(task_irq, true);
    add_repeating_timer_us(-TASK_US, on_timer, NULL, &timer);
    driver.out_chars = out;
    driver.in_chars = in;
#if PICO_STDIO_ENABLE_CRLF_SUPPORT
    driver.crlf_enabled = true;
#endif
    stdio_set_driver_enabled(&driver, true);
}

SerialUSB::operator bool() { return tud_cdc_connected(); }
int SerialUSB::available() { Quiet q; return (int)tud_cdc_available(); }
int SerialUSB::read() { Quiet q; return tud_cdc_available() ? (int)tud_cdc_read_char() : -1; }
int SerialUSB::peek() { Quiet q; uint8_t c; return tud_cdc_peek(&c) ? c : -1; }
int SerialUSB::availableForWrite() { Quiet q; return (int)tud_cdc_write_available(); }
void SerialUSB::flush() { Quiet q; tud_cdc_write_flush(); }

size_t SerialUSB::write(const uint8_t *data, size_t n)
{
    size_t done = 0;
    while (done < n && !opened) {
        { Quiet q; if (!opened) while (done < n && early_count < sizeof early) { early[early_count] = data[done++]; early_count = early_count + 1; } }
        if (done < n && (__get_current_exception() || time_us_64() > FIND_US)) return done;
    }
    absolute_time_t end = make_timeout_time_us(WAIT_US);
    while (done < n) {
        uint32_t k;
        { Quiet q; k = tud_cdc_write_available() || !tud_cdc_connected() ? tud_cdc_write(data + done, n - done) : 0; tud_cdc_write_flush(); }
        done += k;
        if (k) end = make_timeout_time_us(WAIT_US);
        else if (!tud_cdc_connected() || __get_current_exception() || time_reached(end)) break;
    }
    return done;
}

/* ---------------- what the PC is told ------------------------------------- */
static const tusb_desc_device_t device = {
    .bLength = sizeof(tusb_desc_device_t), .bDescriptorType = TUSB_DESC_DEVICE, .bcdUSB = 0x0200,
    .bDeviceClass = TUSB_CLASS_MISC, .bDeviceSubClass = MISC_SUBCLASS_COMMON, .bDeviceProtocol = MISC_PROTOCOL_IAD,
    .bMaxPacketSize0 = CFG_TUD_ENDPOINT0_SIZE, .idVendor = 0x2e8a, .idProduct = 0x000a, .bcdDevice = 0x0100,
    .iManufacturer = 1, .iProduct = 2, .iSerialNumber = 0, .bNumConfigurations = 1 };

static const uint8_t configuration[] = {
    TUD_CONFIG_DESCRIPTOR(1, 2, 0, TUD_CONFIG_DESC_LEN + TUD_CDC_DESC_LEN, 0, 250),
    TUD_CDC_DESCRIPTOR(0, 2, 0x81, 8, 0x02, 0x82, 64) };

extern "C" const uint8_t *tud_descriptor_device_cb(void) { return (const uint8_t *)&device; }
extern "C" const uint8_t *tud_descriptor_configuration_cb(uint8_t) { return configuration; }
extern "C" const uint16_t *tud_descriptor_string_cb(uint8_t index, uint16_t)
{
    static const char *const names[] = { "\x09\x04", "Raspberry Pi", "Pico" };
    static uint16_t text[16];
    if (index > 2) return NULL;
    int n = index ? (int)strlen(names[index]) : 1;
    for (int i = 0; i < n; i++) text[i + 1] = (uint8_t)names[index][i];
    if (!index) text[1] = 0x0409;
    text[0] = (uint16_t)(TUSB_DESC_STRING << 8 | (2 * n + 2));
    return text;
}

/* The Arduino IDE opens the port with 1200 baud to load a new sketch. */
extern "C" void tud_cdc_line_coding_cb(uint8_t, cdc_line_coding_t const *line) { if (line->bit_rate == 1200) reset_usb_boot(0, 0); }
