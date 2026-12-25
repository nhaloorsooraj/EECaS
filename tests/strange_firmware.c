/* strange_firmware.c - programs from others may be damaged on purpose. None may write outside the memory of the chip, or crash.
 *   strange_firmware <folder for its files> */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../engines/api/rp2040emu_api.h"
#include "../engines/debug/dwarf.h"

static char path[4096];
static int failed;

static void le(uint8_t *b, uint32_t v, int n) { for (int i = 0; i < n; i++) b[i] = (uint8_t)(v >> (8 * i)); }
static void write_file(const void *data, size_t n)
{
    FILE *f = fopen(path, "wb");
    if (!f || fwrite(data, 1, n, f) != n || fclose(f)) { fprintf(stderr, "cannot write %s\n", path); exit(2); }
}
static void check(const char *what, int ok) { printf("%s  %s\n", ok ? "ok  " : "FAIL", what); fflush(stdout); failed += !ok; }
static void refused(const char *what)
{
    emu_t *e = emu_open(path, "atmega328p");
    check(what, !e);
    if (e) emu_close(e);
}

static size_t elf_head(uint8_t *b, int machine)
{
    memcpy(b, "\177ELF\1\1\1", 7);
    le(b + 16, 2, 2); le(b + 18, (uint32_t)machine, 2); le(b + 20, 1, 4);
    le(b + 28, 52, 4); le(b + 40, 52, 2); le(b + 42, 32, 2); le(b + 46, 40, 2);
    return 52;
}

/* One segment: where it goes, where it is in the file, its size. */
static void segment(uint32_t to, uint32_t from, uint32_t size)
{
    static uint8_t b[4096];
    memset(b, 0, sizeof b);
    elf_head(b, 83);
    le(b + 44, 1, 2);
    le(b + 52, 1, 4); le(b + 56, from, 4); le(b + 60, to, 4); le(b + 64, to, 4); le(b + 68, size, 4); le(b + 72, size, 4);
    write_file(b, sizeof b);
}

/* Debug information with one unit "main0.c": its table of shapes, and its entries. */
static void debug_info(const uint8_t *abbrev, uint32_t abbrevs, const uint8_t *info, uint32_t infos)
{
    static const char names[] = "\0.debug_info\0.debug_abbrev\0.debug_line\0.shstrtab";
    static const uint8_t line[] = { 0, 0, 0, 0, 2, 0, 27, 0, 0, 0, 1, 1, 0xfb, 14, 10, 0, 1, 1, 1, 1, 0, 0, 0, 1, 0, 'm', 'a', 'i', 'n', '0', '.', 'c', 0, 0, 0, 0, 0,
        0, 5, 2, 0, 1, 0, 0, 1, 2, 4, 0, 1, 1 };      /* line 1 is at 0x100 */
    static uint8_t b[4096];
    memset(b, 0, sizeof b);
    uint32_t at = (uint32_t)elf_head(b, 40), from[4], size[4] = { infos + 11, abbrevs, sizeof line, sizeof names };
    for (int k = 0; k < 4; k++) { from[k] = at; at += size[k]; }
    le(b + from[0], infos + 7, 4); le(b + from[0] + 4, 4, 2); b[from[0] + 10] = 4;
    memcpy(b + from[0] + 11, info, infos);
    memcpy(b + from[1], abbrev, abbrevs);
    memcpy(b + from[2], line, sizeof line);
    le(b + from[2], sizeof line - 4, 4);
    memcpy(b + from[3], names, sizeof names);
    le(b + 32, at, 4); le(b + 48, 5, 2); le(b + 50, 4, 2);
    static const uint32_t name[] = { 1, 13, 27, 39 };
    for (int k = 0; k < 4; k++) { uint8_t *s = b + at + 40 * (k + 1); le(s, name[k], 4); le(s + 4, k == 3 ? 3 : 1, 4); le(s + 16, from[k], 4); le(s + 20, size[k], 4); }
    write_file(b, at + 40 * 5);
}

static uint8_t nothing(void *of, uint32_t address) { (void)of; (void)address; return 0; }

int main(int argc, char **argv)
{
    snprintf(path, sizeof path, "%s/strange_firmware.bin", argc > 1 ? argv[1] : ".");
    segment(0xffffff00u, 256, 0x110); refused("ELF: the end of a segment comes round to 0");
    segment(0, 0xffffff00u, 0x110);   refused("ELF: the place in the file comes round to 0");
    segment(0x810000, 0xffffff00u, 0x110); refused("ELF: the same for the EEPROM");
    static const char hex[] = ":02000004FFFFFC\n:20FFF000" "4242424242424242424242424242424242424242424242424242424242424242" "B1\n:00000001FF\n";
    write_file(hex, sizeof hex - 1); refused("HEX: an address that comes round to 0");

    /* A program that erases and reads its flash at 0xff00. The ATmega328P has only 0x8000 bytes: this is what the sanitizers of GCC look at. */
    static const uint16_t eraser[] = { 0xe0e0, 0xefff, 0xe003, 0xbf07, 0x95e8, 0x9004, 0xcfff };
    static uint8_t file[4096];
    segment(0, 256, sizeof eraser);
    FILE *f = fopen(path, "rb");
    if (!f || fread(file, 1, sizeof file, f) != sizeof file) return 2;
    fclose(f);
    for (size_t i = 0; i < sizeof eraser / sizeof *eraser; i++) le(file + 256 + 2 * i, eraser[i], 2);
    write_file(file, sizeof file);
    emu_t *e = emu_open(path, "atmega328p");
    if (e) emu_run_us(e, 100);
    char why[256];
    check("a program that writes behind its flash runs on", e && !emu_stopped(e, why, sizeof why));
    if (e) emu_close(e);

    /* The unit has a name (0x03, form 0x08) and a line table (0x10, form 0x17). Then comes what is strange. */
#define UNIT 1, 0x11, 1, 0x03, 0x08, 0x10, 0x17, 0, 0
#define NAME 1, 'm', 'a', 'i', 'n', '0', '.', 'c', 0, 0, 0, 0, 0
    static const uint8_t big[] = { UNIT, 0x81, 0x80, 0x80, 0x80, 0x08, 0x34, 0, 0, 0, 0 }, one[] = { NAME, 0 };
    debug_info(big, sizeof big, one, sizeof one);
    dwarf_close(dwarf_open(path));
    check("debug information: a shape with the number 2^31 + 1", 1);
    static uint8_t entries[3000] = { NAME, 2 };
    static const uint8_t chain[] = { UNIT, 2, 0x34, 0, 0x03, 0x16, 0, 0, 0 };
    memset(entries + 14, 0x16, sizeof entries - 14);
    debug_info(chain, sizeof chain, entries, sizeof entries);
    dwarf_close(dwarf_open(path));
    check("debug information: a form that says it is another one, again and again", 1);
    /* A variable at 0x20000010 whose type is an array of itself, and has 9 dimensions of 2^32 items. */
    static const uint8_t round[] = { UNIT, 2, 0x34, 0, 0x03, 0x08, 0x02, 0x0a, 0x49, 0x13, 0x3a, 0x0b, 0x3b, 0x0b, 0, 0, 3, 0x01, 1, 0x49, 0x13, 0, 0, 4, 0x21, 0, 0x2f, 0x06, 0, 0, 0 };
#define DIMENSION 4, 0xfe, 0xff, 0xff, 0x7f
    static const uint8_t itself[] = { NAME, 2, 'a', 0, 5, 3, 0x10, 0, 0, 0x20, 39, 0, 0, 0, 1, 1,
        3, 39, 0, 0, 0, DIMENSION, DIMENSION, DIMENSION, DIMENSION, DIMENSION, DIMENSION, DIMENSION, DIMENSION, DIMENSION, 0, 0 };
    debug_info(round, sizeof round, itself, sizeof itself);
    dwarf_t *d = dwarf_open(path);
    static char text[1 << 12];
    sink_t out = { text, 0, sizeof text, false };
    if (d) dwarf_globals(d, nothing, NULL, &out);
    check("debug information: an array of itself", d && strstr(text, "\"n\":\"a\""));
    dwarf_close(d);
    remove(path);
    return failed;
}
