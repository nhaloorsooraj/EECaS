/*
 * dwarf.h - what the compiler wrote into an ELF file about the program: lines, functions, variables.
 *
 * Reads DWARF 2 to 4 of the user's own file only, see is_own(). Library code without it is no obstacle.
 */
#ifndef DWARF_H
#define DWARF_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct dwarf dwarf_t;

typedef struct { char *at; size_t size, room; bool full; } sink_t;               /* text that is being written */
void put(sink_t *out, const char *s);
void put_c(sink_t *out, int c);
void put_f(sink_t *out, const char *format, ...);

#define DWARF_REGS 40
typedef struct {
    uint32_t r[DWARF_REGS];           /* with the numbers of DWARF: ARM 0 to 15, AVR 0 to 31 and SP as 32 */
    uint32_t pc, cfa;                 /* cfa: the stack pointer before the function was called */
} dwarf_frame_t;

/* Memory as the program sees it. For AVR, DWARF_FLASH is added to addresses in the flash. */
#define DWARF_FLASH 0x1000000u
typedef uint8_t (*dwarf_read)(void *of, uint32_t address);

typedef struct { uint32_t from, to; int line; bool starts; } dwarf_row_t;      /* starts: `from` begins a statement */

dwarf_t *dwarf_open(const char *elf);                                          /* NULL: not an ELF, or nothing about lines in it */
void     dwarf_close(dwarf_t *d);
bool     dwarf_is_avr(const dwarf_t *d);
bool     dwarf_row(const dwarf_t *d, uint32_t pc, dwarf_row_t *row);            /* false: not in the user's file */
const char *dwarf_function(const dwarf_t *d, uint32_t pc, uint32_t *from);
uint32_t dwarf_body(const dwarf_t *d, uint32_t from);                          /* where the statements of the function at `from` begin */
/* Addresses for a stop at `line`, or at the next line that has code: *line is changed to it. */
int      dwarf_places(const dwarf_t *d, int *line, uint32_t *at, int max);
bool     dwarf_unwind(const dwarf_t *d, dwarf_frame_t *f, dwarf_frame_t *caller, dwarf_read read, void *of);   /* fills f->cfa too */
/* JSON: [{"n": name, "t": type, "v": value, "c": [parts]}, ...] */
void     dwarf_locals(const dwarf_t *d, const dwarf_frame_t *f, dwarf_read read, void *of, sink_t *out);
void     dwarf_globals(const dwarf_t *d, dwarf_read read, void *of, sink_t *out);
#endif
