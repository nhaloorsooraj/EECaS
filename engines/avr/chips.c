/*
 * chips.c - the AVR chips that can be emulated. Numbers are from the datasheets: ATmega328P DS40002061, ATmega2560 DS40002211,
 * ATmega32U4 Atmel-7766, ATmega1284P Atmel-42719, ATtiny85 Atmel-2586.
 */
#include "chips.h"
#include <string.h>
#include "../../thirdparty/simavr/sim/sim_avr.h"
#include "../../thirdparty/simavr/sim/sim_gdb.h"
#include "../../thirdparty/simavr/sim/sim_cmds.h"
#include "../../thirdparty/simavr/sim/sim_vcd_file.h"

#define MHZ(n) (1000000u / (n))
#define NO -1

/* Timers of the ATmega chips, which differ only in vectors and pins. */
#define TIMER0(va, vb, vo, pa, pb, pc) { TIMER_8, false, 0x44, 0x45, 0x46, { 0x47, 0x48 }, 0, 0, 0x35, 0x6e, { 1, 2, 3, 0, 5 }, { va, vb, 0, vo, 0 }, { pa, pb, NO }, pc, NO }
#define TIMER2(va, vb, vo, pa, pb)     { TIMER_8, true, 0xb0, 0xb1, 0xb2, { 0xb3, 0xb4 }, 0, 0, 0x37, 0x70, { 1, 2, 3, 0, 5 }, { va, vb, 0, vo, 0 }, { pa, pb, NO }, NO, NO }
#define WIDE(n, at, vi, va, vb, vc, vo, pa, pb, pc, clock, capture) \
    { TIMER_16, false, at, at + 1, at + 4, { at + 8, at + 10, at + 12 }, 0, at + 6, 0x35 + n, 0x6e + n, { 1, 2, 3, 0, 5 }, { va, vb, vc, vo, vi }, { pa, pb, pc }, clock, capture }
#define MEGA_CONTROL .clock = 0x61, .pull = 0x55, .pull_bit = 4, .sleep = 0x53, .sleep_bit = 1

static const chip_info_t chips[] = {
{ .name = "atmega328p", .ps = MHZ(16),
  .port = { { 'B', 0x23, { 8, 9, 10, 11, 12, 13, NO, NO } }, { 'C', 0x26, { 14, 15, 16, 17, 18, 19, NO, NO } }, { 'D', 0x29, { 0, 1, 2, 3, 4, 5, 6, 7 } } },
  .timers = 3, .timer = { TIMER0(14, 15, 16, 6, 5, 4), WIDE(1, 0x80, 10, 11, 12, 0, 13, 9, 10, NO, 5, 8), TIMER2(7, 8, 9, 11, 3) },
  .usarts = 1, .usart = { { 0xc0, 18, 19, 20, 0, 1 } }, .spi = { 17, 10, 11, 12, 13 }, .twi = { 24, 18, 19 },
  .analog = { 14, 15, 16, 17, 18, 19, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO }, .compare = { 6, 7 }, MEGA_CONTROL },

/* 0 to 69 as on the Arduino Mega. 70 to 85: PD4 PD5 PD6 PE2 PE6 PE7 PG3 PG4 PH2 PH7 PJ2 to PJ7. */
{ .name = "atmega2560", .ps = MHZ(16),
  .port = { { 'A', 0x20, { 22, 23, 24, 25, 26, 27, 28, 29 } }, { 'B', 0x23, { 53, 52, 51, 50, 10, 11, 12, 13 } }, { 'C', 0x26, { 37, 36, 35, 34, 33, 32, 31, 30 } },
            { 'D', 0x29, { 21, 20, 19, 18, 70, 71, 72, 38 } }, { 'E', 0x2c, { 0, 1, 73, 5, 2, 3, 74, 75 } }, { 'F', 0x2f, { 54, 55, 56, 57, 58, 59, 60, 61 } },
            { 'G', 0x32, { 41, 40, 39, 76, 77, 4, NO, NO } }, { 'H', 0x100, { 17, 16, 78, 6, 7, 8, 9, 79 } }, { 'J', 0x103, { 15, 14, 80, 81, 82, 83, 84, 85 } },
            { 'K', 0x106, { 62, 63, 64, 65, 66, 67, 68, 69 } }, { 'L', 0x109, { 49, 48, 47, 46, 45, 44, 43, 42 } } },
  .timers = 6, .timer = { TIMER0(21, 22, 23, 13, 4, 38), WIDE(1, 0x80, 16, 17, 18, 19, 20, 11, 12, 13, 72, 70), TIMER2(13, 14, 15, 10, 9),
            WIDE(3, 0x90, 31, 32, 33, 34, 35, 5, 2, 3, 74, 75), WIDE(4, 0xa0, 41, 42, 43, 44, 45, 6, 7, 8, 79, 49), WIDE(5, 0x120, 46, 47, 48, 49, 50, 46, 45, 44, 47, 48) },
  .usarts = 4, .usart = { { 0xc0, 25, 26, 27, 0, 1 }, { 0xc8, 36, 37, 38, 19, 18 }, { 0xd0, 51, 52, 53, 17, 16 }, { 0x130, 54, 55, 56, 15, 14 } },
  .spi = { 24, 53, 51, 50, 52 }, .twi = { 39, 20, 21 }, .analog = { 54, 55, 56, 57, 58, 59, 60, 61, 62, 63, 64, 65, 66, 67, 68, 69 }, .compare = { 73, 5 }, MEGA_CONTROL },

/* 0 to 23 as on the Arduino Leonardo, where 14 to 17 are MISO SCK MOSI SS and 18 to 23 are A0 to A5. 24 PD5, 25 PE2. */
{ .name = "atmega32u4", .ps = MHZ(16), .usb = true,
  .port = { { 'B', 0x23, { 17, 15, 16, 14, 8, 9, 10, 11 } }, { 'C', 0x26, { NO, NO, NO, NO, NO, NO, 5, 13 } }, { 'D', 0x29, { 3, 2, 0, 1, 4, 24, 12, 6 } },
            { 'E', 0x2c, { NO, NO, 25, NO, NO, NO, 7, NO } }, { 'F', 0x2f, { 23, 22, NO, NO, 21, 20, 19, 18 } } },
  .timers = 4, .timer = { TIMER0(21, 22, 23, 11, 3, 6), WIDE(1, 0x80, 16, 17, 18, 19, 20, 9, 10, 11, 12, 4), WIDE(3, 0x90, 31, 32, 33, 34, 35, 5, NO, NO, NO, 13),
            { TIMER_FAST, false, 0xc0, 0xc1, 0xbe, { 0xcf, 0xd0, 0xd2 }, 0xd1, 0, 0x39, 0x72, { 6, 5, 7, 2, 0 }, { 38, 39, 40, 41, 0 }, { 13, 10, 6 }, NO, NO } },
  .usarts = 1, .usart = { { 0xc8, 25, 26, 27, 0, 1 } }, .spi = { 24, 17, 16, 14, 15 }, .twi = { 36, 2, 3 },
  .analog = { 23, 22, NO, NO, 21, 20, 19, 18, 4, 12, 6, 8, 9, 10, NO, NO }, .compare = { 7, NO }, MEGA_CONTROL },

/* No Arduino board has it. Numbered as most cores for it do: PB0 to PB7, PD, PC, PA. */
{ .name = "atmega1284p", .ps = MHZ(16),
  .port = { { 'A', 0x20, { 24, 25, 26, 27, 28, 29, 30, 31 } }, { 'B', 0x23, { 0, 1, 2, 3, 4, 5, 6, 7 } }, { 'C', 0x26, { 16, 17, 18, 19, 20, 21, 22, 23 } }, { 'D', 0x29, { 8, 9, 10, 11, 12, 13, 14, 15 } } },
  .timers = 4, .timer = { TIMER0(16, 17, 18, 3, 4, 0), WIDE(1, 0x80, 12, 13, 14, 0, 15, 13, 12, NO, 1, 14), TIMER2(9, 10, 11, 15, 14), WIDE(3, 0x90, 31, 32, 33, 0, 34, 6, 7, NO, 8, 5) },
  .usarts = 2, .usart = { { 0xc0, 20, 21, 22, 8, 9 }, { 0xc8, 28, 29, 30, 10, 11 } }, .spi = { 19, 4, 5, 6, 7 }, .twi = { 26, 17, 16 },
  .analog = { 24, 25, 26, 27, 28, 29, 30, 31, NO, NO, NO, NO, NO, NO, NO, NO }, .compare = { 2, 3 }, MEGA_CONTROL },

/* Its own clock, without the division by 8 that new chips come with: every core for it sets that fuse. */
{ .name = "attiny85", .ps = MHZ(8), .port = { { 'B', 0x36, { 0, 1, 2, 3, 4, 5, NO, NO } } },
  .timers = 2, .timer = { { TIMER_8, false, 0x4a, 0x53, 0x52, { 0x49, 0x48 }, 0, 0, 0x58, 0x59, { 4, 3, 0, 1, 0 }, { 10, 11, 0, 5, 0 }, { 0, 1, NO }, 2, NO },
            { TIMER_TINY, false, 0x50, 0x4c, 0x4f, { 0x4e, 0x4b }, 0x4d, 0, 0x58, 0x59, { 6, 5, 0, 2, 0 }, { 3, 9, 0, 4, 0 }, { 1, 4, NO }, NO, NO } },
  .analog = { 5, 2, 4, 3, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO, NO }, .compare = { 0, 1 }, .clock = 0x46, .pull = 0x55, .pull_bit = 6, .sleep = 0x55, .sleep_bit = 3 },
};

const chip_info_t *chip_info(const char *name)
{
    for (size_t i = 0; i < sizeof chips / sizeof *chips; i++) if (!strcmp(name, chips[i].name)) return &chips[i];
    return NULL;
}

extern avr_kind_t chip328, chip2560, chip32u4, chip1284, chip85;
avr_kind_t *avr_kind[] = { &chip328, &chip2560, &chip32u4, &chip1284, &chip85, NULL };

/* simavr's debugger, wave files and commands of the program to the emulator: not used here. */
int  avr_gdb_init(avr_t *avr) { (void)avr; return -1; }
void avr_deinit_gdb(avr_t *avr) { (void)avr; }
int  avr_gdb_processor(avr_t *avr, int sleep) { (void)avr; (void)sleep; return 0; }
void avr_gdb_handle_watchpoints(avr_t *avr, uint16_t addr, enum avr_gdb_watch_type type) { (void)avr; (void)addr; (void)type; }
void avr_gdb_handle_break(avr_t *avr) { (void)avr; }
void avr_vcd_close(avr_vcd_t *vcd) { (void)vcd; }
void avr_cmd_init(avr_t *avr) { (void)avr; }
void avr_cmd_set_register(avr_t *avr, avr_io_addr_t addr) { (void)avr; (void)addr; }
