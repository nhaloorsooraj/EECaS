/* rp2040emu_api.h - small C API for embedding the emulator (used by the Godot GUI).
 * Build as a shared library: the sources of engines/rp2040 except main.c and vcd.c, plus those of api. */
#ifndef RP2040EMU_API_H
#define RP2040EMU_API_H
#include <stdint.h>

#ifdef _WIN32
#define EMU_API __declspec(dllexport)
#else
#define EMU_API __attribute__((visibility("default")))
#endif

typedef struct rp2040 emu_t;
typedef struct emu_link emu_link_t;
#define LINK_CHIPS 16
#define LINK_JOINS 256
#define LINK_PINS  32                                 /* on one wire */

EMU_API emu_t      *emu_open(const char *firmware, const char *chip);   /* .uf2/.elf/.bin; NULL firmware = blank chip. An ELF for AVR or a .hex: `chip`, see avr/chips.c. NULL: from the file, else an ATmega328P */
EMU_API const char *emu_error(void);                  /* why the last emu_open failed */
EMU_API void        emu_close(emu_t *e);
EMU_API void        emu_reset(emu_t *e);              /* power-on reset, firmware kept */
EMU_API void        emu_run_us(emu_t *e, double us);  /* advance emulated time */
/* Boards that are wired to each other run together: "0:1=1:0 ..." joins pin 1 of chip 0 and pin 0 of chip 1.
 * A chip may be NULL. Pins of the ATmega328P: 0 to 13 are D0 to D13, 14 to 19 are A0 to A5. Other AVR chips: the numbers of Arduino. */
EMU_API emu_link_t *emu_link(emu_t **chips, int count, const char *joins);
EMU_API void        emu_unlink(emu_link_t *l);        /* before one of its chips is closed */
EMU_API void        emu_link_run(emu_link_t *l, double us);
EMU_API double      emu_time_us(emu_t *e);
EMU_API int         emu_pins(emu_t *e);               /* 30, or 96 for an AVR: not all of them exist */
/* In the next four, bit 0 is the pin `from`. */
EMU_API uint32_t    emu_gpio_out(emu_t *e, int from); /* level each GPIO drives (valid where oe=1) */
EMU_API uint32_t    emu_gpio_oe(emu_t *e, int from);  /* 1 = the chip drives this GPIO */
EMU_API uint32_t    emu_gpio_level(emu_t *e, int from);         /* level seen on each pad */
EMU_API void        emu_gpio_drive(emu_t *e, int pin, int level);   /* 0/1, or -1 to release */
EMU_API uint32_t    emu_gpio_pulls(emu_t *e, int up, int from);     /* pads with pull-up (up=1) / pull-down (up=0) on */
EMU_API int         emu_console_read(emu_t *e, char *buf, int max); /* UART0/USB CDC output */
EMU_API void        emu_console_write(emu_t *e, int ch);            /* keyboard -> USB CDC or UART0 */
EMU_API void        emu_adc_volts(emu_t *e, int channel, double volts); /* voltage on GP26 + channel, or A0 + channel */

/* Displays wired to GPIOs (devices.c). One line each, '\n' between them; unconnected pins are -1:
 *   oled <addr hex> <sda> <scl> <width> <height> <column offset>      SSD1306 (offset 0) / SH1106 (offset 2)
 *   lcdi2c <addr hex> <sda> <scl> <columns> <rows>                    HD44780 behind a PCF8574
 *   lcd <rs> <rw> <e> <d0> ... <d7> <columns> <rows>                  HD44780, 4 or 8 data lines
 *   part <supply volts> <net>:<gpio>,... <name> <pin names> <code>    a custom part, see behaviour.c
 *   circuit <net>:<gpio>,... <text>                                   ICs and other parts in the IC engine, see circuit.c
 * In the last two, a net is any number that is the same for joined pins, gpio is -1 for nets not on this Pico, and
 * name, pin names ('\n' between them) and code are %-encoded. Replaces all earlier devices, but a device that was
 * there before keeps its state. Returns how many lines were understood. */
EMU_API int         emu_set_devices(emu_t *e, const char *lines);
/* Picture of device i, one byte per pixel (0 or 255). Returns the byte count, or 0 if it has not
 * changed since *version (which is updated). flags: 1 = display on, 2 = backlight on, 4 = three bytes a pixel (RGB). */
EMU_API int         emu_device_frame(emu_t *e, int i, uint32_t *version, int *width, int *height, int *flags, uint8_t *buf, int max);
/* Custom parts: "net:volts ..." from the rest of the circuit ("-" = nothing); a slider; all states as JSON;
 * and a check of a behaviour, which returns "" or "line 3: ...". */
EMU_API void        emu_set_nets(emu_t *e, const char *text);
EMU_API void        emu_device_input(emu_t *e, int i, const char *name, double value);
EMU_API void        emu_part_hear(emu_t *e, const char *part, const char *bytes, int n);      /* what the user says to a chip of the circuit, by its name there */
EMU_API int         emu_device_states(emu_t *e, char *buf, int max);
EMU_API const char *emu_check_behaviour(const char *names, const char *code);
/* An oscilloscope: `count` samples (up to 4096), one every interval_us, of up to 4 channels: "n12" a net of the circuit, "g5" a GPIO.
 * They are taken around the moment when channel `trigger` (-1: at once) passes `level`: edge 1 rising, -1 falling, 0 both.
 * After wait_us it goes on without. Returns the number of channels, 0 if something is wrong. */
EMU_API int         emu_scope(emu_t *e, double interval_us, int count, int trigger, double level, int edge, double wait_us, const char *channels);
/* Once, when all samples are there: how many, the channels next to each other. hit: the sample at the trigger, or -1. Else 0. */
EMU_API int         emu_scope_read(emu_t *e, float *out, int max, int *channels, int *hit);
/* A logic analyser: every change on up to 16 nets or GPIOs "n12 g5 ...", for length_us around the trigger, which is an edge (1 up, -1 down, 0 both)
 * of one of them, or -1 to begin at once. Returns the number of nets. */
EMU_API int         emu_logic(emu_t *e, double length_us, int trigger, int edge, double level, const char *lines);
/* The changes, once, when it has them all or with `stop`; else 0. Times are in us, bit 0 is the first net; hit is -1 without a trigger. */
EMU_API int         emu_logic_read(emu_t *e, int stop, double *time, uint16_t *bits, int max, double *hit, double *end);
/* The models of the IC engine as JSON, see engines/icsim/include/icsim.h. */
EMU_API int         emu_models(char *json, int max);
/* Debugger for C, Arduino and assembly, see engines/debug. It needs an ELF whose own file was compiled with -g -gdwarf-4. */
EMU_API int         emu_breakpoints(emu_t *e, const int *lines, int count, int *places);   /* all of them; places: where each really is, 0 = nowhere. Returns 0 without lines */
EMU_API int         emu_step(emu_t *e, int how);                    /* 0 go on, 1 the next line, 2 without going into functions, 3 to the end of the function */
EMU_API int         emu_held(emu_t *e);                             /* it stands at a breakpoint or after a step: no time passes */
EMU_API int         emu_debug_state(emu_t *e, int frame, char *json, int max);      /* where it is, functions, registers, variables */
EMU_API int         emu_stopped(emu_t *e, char *reason, int max);   /* 1 if the firmware stopped */
#endif
