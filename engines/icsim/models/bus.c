/* bus.c - memories, port expanders, converters and clocks on I2C and SPI. */
#include "../include/icsim.h"

static int address_bits(ic_t *ic, int first) { return ic_read(ic, first) | ic_read(ic, first + 1) << 1 | ic_read(ic, first + 2) << 2; }

/* ---------------- 24C32 and 24C256: memory ------------------------------------- */
typedef struct { int bytes, page; } size_info_t;
typedef struct { int at; uint8_t inverted[]; } eeprom_t;      /* an empty memory is full of 0xff */
static bool eeprom_start(ic_t *ic, int address, bool reading) { (void)reading; return address == (0x50 | address_bits(ic, 0)); }
static void eeprom_write(ic_t *ic, uint8_t b, int index)
{
    IC_STATE(eeprom_t, m);
    const size_info_t *size = ic_model(ic)->data;
    if (index < 2) { m->at = (index ? m->at << 8 | b : b) & (size->bytes - 1); return; }
    if (!ic_read(ic, 6)) m->inverted[m->at] = (uint8_t)~b;
    m->at = (m->at & ~(size->page - 1)) | ((m->at + 1) & (size->page - 1));      /* stays in the page */
}
static uint8_t eeprom_read(ic_t *ic, int index)
{
    IC_STATE(eeprom_t, m);
    const size_info_t *size = ic_model(ic)->data;
    (void)index;
    uint8_t b = (uint8_t)~m->inverted[m->at];
    m->at = (m->at + 1) & (size->bytes - 1);
    return b;
}
static const ic_i2c_t eeprom_bus = { eeprom_start, eeprom_write, eeprom_read, NULL, "SDA", "SCL" };
static const size_info_t c32 = { 4096, 32 }, c256 = { 32768, 64 };
#define EEPROM(NAME, TITLE, SIZE, BYTES) { .name = NAME, .title = TITLE, .group = "I2C and SPI", .pins = "A0 A1 A2 GND- SDA* SCL WP VCC+", .state_size = sizeof(eeprom_t) + BYTES, .data = &SIZE, .i2c = &eeprom_bus }
static const ic_model_t m24c32 = EEPROM("24C32", "Memory, 4096 bytes, I2C", c32, 4096), m24c256 = EEPROM("24C256", "Memory, 32768 bytes, I2C", c256, 32768);

/* ---------------- PCF8574: 8 pins ------------------------------------------------ */
#define PULL_OHMS 33000.0                     /* a high pin is only pulled: about 100 uA */
typedef struct { uint8_t out; uint8_t seen; } expander_t;
static const uint8_t PORT[] = { 3, 4, 5, 6, 8, 9, 10, 11 };
static uint8_t expander_pins(ic_t *ic) { int v = 0; for (int i = 0; i < 8; i++) v |= ic_read(ic, PORT[i]) << i; return (uint8_t)v; }
static void expander_show(ic_t *ic)
{
    IC_STATE(expander_t, p);
    for (int i = 0; i < 8; i++) if (p->out >> i & 1) ic_drive_from(ic, PORT[i], 15, 0, PULL_OHMS, IC_US(4)); else ic_drive_from(ic, PORT[i], 7, 0, 40, IC_US(4));
}
static void expander_seen(ic_t *ic) { IC_STATE(expander_t, p); p->seen = expander_pins(ic); ic_release(ic, 12, IC_US(4)); }
static void expander_power(ic_t *ic) { IC_STATE(expander_t, p); p->out = 0xff; expander_show(ic); p->seen = 0xff; }
static bool expander_start(ic_t *ic, int address, bool reading) { (void)reading; return address == (*(const int *)ic_model(ic)->data | address_bits(ic, 0)); }
static void expander_write(ic_t *ic, uint8_t b, int index) 
{
    IC_STATE(expander_t, p);
    (void)index;
    expander_seen(ic);
    p->seen |= b & ~p->out;                   /* what the chip changes itself is no news: these pins rise now */
    p->out = b;
    expander_show(ic);
}
static uint8_t expander_read(ic_t *ic, int index) { (void)index; expander_seen(ic); return expander_pins(ic); }
static void expander_edge(ic_t *ic, int pin, int level)      /* INT goes low when an input changes */
{
    IC_STATE(expander_t, p);
    (void)pin; (void)level;
    if ((expander_pins(ic) ^ p->seen) & p->out) ic_drive_from(ic, 12, 7, 0, 40, IC_US(4)); else ic_release(ic, 12, IC_US(4));
}
static const ic_i2c_t expander_bus = { expander_start, expander_write, expander_read, NULL, "SDA", "SCL" };
static const int AT_20 = 0x20, AT_38 = 0x38;
#define EXPANDER(NAME, TITLE, AT) { .name = NAME, .title = TITLE, .group = "I2C and SPI", .pins = "A0 A1 A2 P0* P1* P2* P3* GND- P4* P5* P6* P7* /INT> SCL SDA* VCC+", .state_size = sizeof(expander_t), .data = &AT, \
    .i2c = &expander_bus, .start = expander_power, .on_edge = expander_edge }
static const ic_model_t pcf8574 = EXPANDER("PCF8574", "8 more pins, I2C from 0x20", AT_20), pcf8574a = EXPANDER("PCF8574A", "8 more pins, I2C from 0x38", AT_38);

/* ---------------- DS3231: clock ---------------------------------------------------- */
typedef struct { uint8_t reg[19]; int at; } rtc_t;
static uint8_t bcd(int v) { return (uint8_t)(v / 10 << 4 | v % 10); }
static int number(uint8_t b) { return (b >> 4) * 10 + (b & 15); }
static void rtc_second(ic_t *ic, int id)
{
    IC_STATE(rtc_t, r);
    static const uint8_t days[] = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 };
    uint8_t *t = r->reg;
    ic_timer(ic, id, IC_MS(1000));
    int second = number(t[0] & 0x7f) + 1, minute = number(t[1] & 0x7f);
    t[0] = bcd(second % 60);
    if (second < 60) return;
    t[1] = bcd(++minute % 60);
    if (minute < 60) return;
    bool twelve = t[2] & 0x40;
    int hour = twelve ? number(t[2] & 0x1f) % 12 + (t[2] & 0x20 ? 12 : 0) : number(t[2] & 0x3f);
    hour = (hour + 1) % 24;
    t[2] = twelve ? (uint8_t)(0x40 | (hour >= 12 ? 0x20 : 0) | bcd((hour + 11) % 12 + 1)) : bcd(hour);
    if (hour) return;
    t[3] = (uint8_t)(t[3] % 7 + 1);
    int day = number(t[4] & 0x3f) + 1, month = number(t[5] & 0x1f), year = number(t[6]);
    if (month < 1 || month > 12) month = 1;
    if (day > days[month - 1] + (month == 2 && year % 4 == 0)) { day = 1; month++; }
    if (month > 12) { month = 1; t[6] = bcd((year + 1) % 100); }
    t[4] = bcd(day);
    t[5] = (uint8_t)((t[5] & 0x80) | bcd(month));
}
static void rtc_power(ic_t *ic)
{
    IC_STATE(rtc_t, r);
    static const uint8_t first[19] = { 0, 0, 0, 6, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0x1c, 0x88, 0, 25, 0 };      /* Saturday, 1 January 2000, 25 degrees */
    for (int i = 0; i < 19; i++) r->reg[i] = first[i];
    ic_timer(ic, 0, IC_MS(1000));
}
static bool rtc_start(ic_t *ic, int address, bool reading)
{
    IC_STATE(rtc_t, r);
    (void)reading;
    if (address != 0x68) return false;
    double heat = ic_param(ic, "temperature");
    int quarters = (int)(heat * 4 + (heat < 0 ? -0.5 : 0.5));
    r->reg[17] = (uint8_t)(quarters >> 2); r->reg[18] = (uint8_t)((quarters & 3) << 6);
    return true;
}
static void rtc_write(ic_t *ic, uint8_t b, int index)
{
    IC_STATE(rtc_t, r);
    if (!index) { r->at = b % 19; return; }
    if (r->at == 0) ic_timer(ic, 0, IC_MS(1000));      /* setting the seconds starts a new one */
    if (r->at < 17) r->reg[r->at] = b;
    r->at = (r->at + 1) % 19;
}
static uint8_t rtc_read(ic_t *ic, int index) { IC_STATE(rtc_t, r); (void)index; uint8_t b = r->reg[r->at]; r->at = (r->at + 1) % 19; return b; }
static const ic_i2c_t rtc_bus = { rtc_start, rtc_write, rtc_read, NULL, "SDA", "SCL" };
static const ic_model_t ds3231 = { .name = "DS3231", .title = "Clock and calendar, I2C 0x68", .group = "I2C and SPI", .pins = "32K. VCC+ /INT. /RST. NC. NC. NC. NC. NC. NC. NC. NC. GND- VBAT. SDA* SCL",
    .params = "temperature=25:C", .state_size = sizeof(rtc_t), .i2c = &rtc_bus, .start = rtc_power, .on_timer = rtc_second };

/* ---------------- MCP3008 and MCP3004: voltages --------------------------------------- */
enum { ADC_CS = 1, ADC_DIN, ADC_DOUT, ADC_CLK };      /* counted from the last input */
typedef struct { int clocks, command, value; } adc_t;
static void adc_edge(ic_t *ic, int pin, int level)
{
    IC_STATE(adc_t, a);
    int channels = *(const int *)ic_model(ic)->data, base = channels == 8 ? 8 : 6, cs = base + ADC_CS, out = base + ADC_DOUT;
    int top = channels == 8 ? 14 : 12, ground = channels == 8 ? 13 : 11;
    if (pin == cs) { a->clocks = a->command = 0; ic_release(ic, out, IC_NS(100)); return; }
    if (pin != base + ADC_CLK || ic_read(ic, cs)) return;
    if (level) {                              /* a start bit, then single or difference and three address bits */
        if (a->clocks || ic_read(ic, base + ADC_DIN)) a->clocks++;
        if (a->clocks >= 2 && a->clocks <= 5) a->command = a->command << 1 | ic_read(ic, base + ADC_DIN);
        if (a->clocks != 6) return;
        int channel = a->command & (channels - 1);
        double v = ic_volts(ic, channel) - ic_volts(ic, a->command & 8 ? ground : channel ^ 1), full = ic_volts(ic, top) - ic_volts(ic, ground);
        int value = full > 0 ? (int)(v / full * 1024) : 0;
        a->value = value < 0 ? 0 : value > 1023 ? 1023 : value;
    } else if (a->clocks == 6) ic_drive(ic, out, 0, IC_NS(125));      /* a zero, then ten bits, then zeros */
    else if (a->clocks > 6) ic_drive(ic, out, a->clocks <= 16 ? a->value >> (16 - a->clocks) & 1 : 0, IC_NS(125));
}
static const int EIGHT = 8, FOUR = 4;
#define ADC(NAME, TITLE, PINS, N) { .name = NAME, .title = TITLE, .group = "I2C and SPI", .pins = PINS, .state_size = sizeof(adc_t), .data = &N, .on_edge = adc_edge }
static const ic_model_t mcp3008 = ADC("MCP3008", "8 voltages, 10 bits, SPI", "CH0= CH1= CH2= CH3= CH4= CH5= CH6= CH7= DGND- /CS DIN DOUT> CLK AGND= VREF= VDD+", EIGHT);
static const ic_model_t mcp3004 = ADC("MCP3004", "4 voltages, 10 bits, SPI", "CH0= CH1= CH2= CH3= NC. NC. DGND- /CS DIN DOUT> CLK AGND= VREF= VDD+", FOUR);

const ic_model_t *const bus_models[] = { &m24c32, &m24c256, &pcf8574, &pcf8574a, &ds3231, &mcp3008, &mcp3004, NULL };
