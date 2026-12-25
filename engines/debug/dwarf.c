/*
 * dwarf.c - reads the lines, functions and variables of a program from its ELF file, see dwarf.h.
 * Numbers and names are those of the DWARF Debugging Information Format, version 4.
 */
#include "dwarf.h"
#include <ctype.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* === CONTROL KNOBS === */
#define DEEP      5                   /* structures in structures that are shown */
#define ITEMS     64                  /* of an array */
#define TEXT      64                  /* characters behind a char pointer */
#define MOST_SHAPES (1u << 20)        /* the numbers of the shapes begin at 1 and have no gaps */
#define EM_AVR    83
#define AVR_DATA  0x800000u           /* the linker puts RAM there */

enum { TAG_ARRAY = 0x01, TAG_CLASS = 0x02, TAG_ENUM = 0x04, TAG_PARAMETER = 0x05, TAG_BLOCK = 0x0b, TAG_MEMBER = 0x0d, TAG_POINTER = 0x0f, TAG_REFERENCE = 0x10,
    TAG_UNIT = 0x11, TAG_STRUCT = 0x13, TAG_TYPEDEF = 0x16, TAG_UNION = 0x17, TAG_INHERIT = 0x1c, TAG_INLINED = 0x1d, TAG_SUBRANGE = 0x21, TAG_BASE = 0x24,
    TAG_CONST = 0x26, TAG_ENUMERATOR = 0x28, TAG_FUNCTION = 0x2e, TAG_VARIABLE = 0x34, TAG_VOLATILE = 0x35, TAG_RESTRICT = 0x37, TAG_RVALUE = 0x42 };

typedef struct { const uint8_t *at; size_t size; } part_t;
typedef struct {
    uint32_t off, parent, end;        /* index of the parent, and of the first entry after its children */
    uint16_t tag;
    uint8_t  encoding, high_is_size;
    const char *name;
    uint32_t type, origin;            /* offsets, 0 = none */
    uint32_t low, high, ranges;
    part_t   where, frame;            /* an expression ... */
    uint32_t list;                    /* ... or an offset + 1 in .debug_loc */
    int      file, line;
    uint32_t size, bits;
    int32_t  bit;                     /* place of a bit field in its structure, -1: none */
    int64_t  value;                   /* constant, upper limit, or offset of a member */
    bool     has_value, has_low, declared;
} die_t;
typedef struct { die_t *die; int count, room; uint32_t low; uint8_t own[256]; } unit_t;

struct dwarf {
    uint8_t *file;
    size_t   size;
    bool     avr;
    uint32_t call_bytes;             /* of an address on the stack of an AVR */
    part_t   info, abbrev, line, str, loc, ranges, frames;
    dwarf_row_t *row;
    int      rows, row_room;
    unit_t  *unit;
    int      units;
};

void put_f(sink_t *out, const char *format, ...)
{
    va_list list;
    va_start(list, format);
    int n = vsnprintf(out->at + out->size, out->room - out->size, format, list);
    va_end(list);
    if (n < 0 || (size_t)n >= out->room - out->size) { out->full = true; out->at[out->size] = 0; } else out->size += (size_t)n;
}
void put(sink_t *out, const char *s) { put_f(out, "%s", s); }
void put_c(sink_t *out, int c) { put_f(out, "%c", c); }

typedef struct { const uint8_t *p, *end; } cursor_t;
static uint32_t number(cursor_t *c, int n) { uint32_t v = 0; for (int i = 0; i < n; i++) if (c->p < c->end) { if (i < 4) v |= (uint32_t)*c->p << (8 * i); c->p++; } return v; }
static uint64_t uleb(cursor_t *c) { uint64_t v = 0; int s = 0; while (c->p < c->end) { uint8_t b = *c->p++; if (s < 64) v |= (uint64_t)(b & 0x7f) << s; s += 7; if (!(b & 0x80)) break; } return v; }
static int64_t sleb(cursor_t *c)
{
    uint64_t v = 0; int s = 0; uint8_t b = 0;
    while (c->p < c->end) { b = *c->p++; if (s < 64) v |= (uint64_t)(b & 0x7f) << s; s += 7; if (!(b & 0x80)) break; }
    if (s < 64 && (b & 0x40)) v |= ~0ull << s;
    return (int64_t)v;
}
static const char *text(cursor_t *c)
{
    const char *s = (const char *)c->p;
    while (c->p < c->end && *c->p) c->p++;
    if (c->p == c->end) return "";
    c->p++;
    return s;
}
static cursor_t over(part_t s, uint32_t from) { if (!s.at) s = (part_t){ (const uint8_t *)"", 0 }; return (cursor_t){ s.at + (from < s.size ? from : s.size), s.at + s.size }; }

/* The file that the user writes is main<board>.<ending>, or sketch.ino through a #line. The core of Arduino has a main.cpp too. */
static bool is_own(const char *path)
{
    const char *n = path;
    for (const char *p = path; *p; p++) if (*p == '/' || *p == '\\') n = p + 1;
    if (!strcmp(n, "sketch.ino")) return true;
    if (strncmp(n, "main", 4) || !isdigit((unsigned char)n[4])) return false;
    for (n += 4; isdigit((unsigned char)*n); n++) { }
    return *n == '.';
}

/* ---------------- entries -------------------------------------------------- */
typedef struct { uint32_t code; const uint8_t *at; } shape_t;

/* Reads one attribute. An expression or block comes back in *block. */
static uint64_t attribute(dwarf_t *d, cursor_t *c, uint32_t form, uint32_t unit, part_t *block, const char **s)
{
    uint64_t n;
    switch (form) {
    case 0x01: return number(c, 4);                                                  /* addr */
    case 0x03: n = number(c, 2); goto block;
    case 0x04: n = number(c, 4); goto block;
    case 0x05: return number(c, 2);
    case 0x06: return number(c, 4);
    case 0x07: { uint64_t low = number(c, 4); return low | (uint64_t)number(c, 4) << 32; }
    case 0x08: *s = text(c); return 0;
    case 0x09: case 0x18: n = uleb(c); goto block;
    case 0x0a: n = number(c, 1); goto block;
    case 0x0b: case 0x0c: return number(c, 1);
    case 0x0d: return (uint64_t)sleb(c);
    case 0x0e: { cursor_t t = over(d->str, number(c, 4)); *s = text(&t); return 0; }
    case 0x0f: return uleb(c);
    case 0x10: return number(c, 4);
    case 0x11: return unit + number(c, 1);
    case 0x12: return unit + number(c, 2);
    case 0x13: return unit + number(c, 4);
    case 0x14: { uint32_t v = number(c, 4); number(c, 4); return unit + v; }
    case 0x15: return unit + uleb(c);
    case 0x16: form = (uint32_t)uleb(c); if (form == 0x16) { c->p = c->end; return 0; } return attribute(d, c, form, unit, block, s);
    case 0x17: return number(c, 4);
    case 0x19: return 1;
    case 0x20: number(c, 8); return 0;
    default: c->p = c->end; return 0;
    }
block:
    if (n > (uint64_t)(c->end - c->p)) n = (uint64_t)(c->end - c->p);
    *block = (part_t){ c->p, (size_t)n };
    c->p += n;
    return 0;
}

static void read_unit(dwarf_t *d, uint32_t start, cursor_t c, uint32_t abbrevs, unit_t *u)
{
    shape_t *shape = NULL;
    uint32_t shapes = 0, room = 0;
    cursor_t a = over(d->abbrev, abbrevs);
    for (uint32_t code; a.p < a.end && (code = (uint32_t)uleb(&a)); ) {
        if (code > MOST_SHAPES) break;
        if (code >= room) { uint32_t more = code * 2 + 64; shape_t *s = realloc(shape, more * sizeof *s); if (!s) break; memset(s + room, 0, (more - room) * sizeof *s); shape = s; room = more; }
        shape[code] = (shape_t){ code, a.p };
        if (code >= shapes) shapes = code + 1;
        uleb(&a); number(&a, 1);
        while (a.p < a.end) { uint64_t name = uleb(&a), form = uleb(&a); if (!name && !form) break; }
    }
    uint32_t parent = 0;
    while (c.p < c.end) {
        uint32_t off = (uint32_t)(c.p - d->info.at), code = (uint32_t)uleb(&c);
        if (!code) {
            if (!u->count) break;
            u->die[parent].end = (uint32_t)u->count;
            if (!parent) break;
            parent = u->die[parent].parent;
            continue;
        }
        if (code >= shapes || !shape[code].at) break;
        if (u->count == u->room) { int more = u->room * 2 + 256; die_t *n = realloc(u->die, (size_t)more * sizeof *n); if (!n) break; u->die = n; u->room = more; }
        die_t *e = &u->die[u->count];
        memset(e, 0, sizeof *e);
        cursor_t s = { shape[code].at, d->abbrev.at + d->abbrev.size };
        e->off = off; e->parent = parent; e->bit = -1;
        e->tag = (uint16_t)uleb(&s);
        bool children = number(&s, 1);
        int32_t old_bit = -1;
        while (s.p < s.end) {
            uint32_t name = (uint32_t)uleb(&s), form = (uint32_t)uleb(&s);
            if (!name && !form) break;
            part_t block = { NULL, 0 };
            const char *str = NULL;
            uint64_t v = attribute(d, &c, form, start, &block, &str);
            switch (name) {
            case 0x02: if (block.at) e->where = block; else e->list = (uint32_t)v + 1; break;
            case 0x03: e->name = str; break;
            case 0x0b: e->size = (uint32_t)v; break;
            case 0x0c: old_bit = (int32_t)v; break;
            case 0x0d: e->bits = (uint32_t)v; break;
            case 0x11: e->low = (uint32_t)v; e->has_low = true; break;
            case 0x12: e->high = (uint32_t)v; e->high_is_size = form != 0x01; break;
            case 0x1c: case 0x2f: case 0x37:
                if (block.at) break;
                if (form == 0x0b) v = (uint64_t)(int64_t)(int8_t)v;
                else if (form == 0x05) v = (uint64_t)(int64_t)(int16_t)v;
                else if (form == 0x06) v = (uint64_t)(int64_t)(int32_t)v;
                if (name == 0x2f && form == 0x0b) v &= 0xff;
                if (name == 0x2f && form == 0x05) v &= 0xffff;
                e->value = name == 0x37 ? (int64_t)v - 1 : (int64_t)v; e->has_value = true; break;
            case 0x31: case 0x47: e->origin = (uint32_t)v; break;
            case 0x38:
                if (block.at) { cursor_t b = { block.at, block.at + block.size }; if (number(&b, 1) == 0x23) v = uleb(&b); }     /* plus_uconst */
                e->value = (int64_t)v; e->has_value = true; break;
            case 0x3a: e->file = (int)v; break;
            case 0x3b: e->line = (int)v; break;
            case 0x3c: e->declared = true; break;
            case 0x3e: e->encoding = (uint8_t)v; break;
            case 0x40: e->frame = block; break;
            case 0x49: e->type = (uint32_t)v; break;
            case 0x55: e->ranges = (uint32_t)v + 1; break;
            case 0x6b: e->bit = (int32_t)v; break;
            default: break;
            }
        }
        if (e->high_is_size) e->high += e->low;
        if (old_bit >= 0) e->bit = (int32_t)((uint64_t)e->value * 8 + (int32_t)(e->size * 8) - old_bit - (int32_t)e->bits);        /* DWARF 2 counts from the other end */
        e->end = (uint32_t)u->count + 1;
        if (children) parent = (uint32_t)u->count;
        u->count++;
    }
    if (u->count) { u->die[0].end = (uint32_t)u->count; u->low = u->die[0].low; }
    free(shape);
}

static const die_t *find(const unit_t *u, uint32_t off)
{
    int a = 0, b = u->count - 1;
    while (off && a <= b) {
        int m = (a + b) / 2;
        if (u->die[m].off == off) return &u->die[m];
        if (u->die[m].off < off) a = m + 1; else b = m - 1;
    }
    return NULL;
}
/* Inlined and separated functions have their names and types in another entry. */
static const char *name_of(const unit_t *u, const die_t *e) { for (int i = 0; e && i < 4; i++) { if (e->name) return e->name; e = find(u, e->origin); } return ""; }
static uint32_t type_of(const unit_t *u, const die_t *e) { for (int i = 0; e && i < 4; i++) { if (e->type) return e->type; e = find(u, e->origin); } return 0; }
static const die_t *source_of(const unit_t *u, const die_t *e) { for (int i = 0; e && i < 4; i++) { if (e->line) return e; e = find(u, e->origin); } return NULL; }

static bool covers(const dwarf_t *d, const unit_t *u, const die_t *e, uint32_t pc)
{
    if (!e->ranges) return e->has_low && pc >= e->low && pc < e->high;
    cursor_t c = over(d->ranges, e->ranges - 1);
    uint32_t base = u->low;
    while (c.p + 8 <= c.end) {
        uint32_t a = number(&c, 4), b = number(&c, 4);
        if (!a && !b) return false;
        if (a == 0xffffffffu) base = b;
        else if (pc >= base + a && pc < base + b) return true;
    }
    return false;
}

/* ---------------- lines ---------------------------------------------------- */
static void add_row(dwarf_t *d, dwarf_row_t r)
{
    if (d->rows == d->row_room) { int more = d->row_room * 2 + 256; dwarf_row_t *n = realloc(d->row, (size_t)more * sizeof *n); if (!n) return; d->row = n; d->row_room = more; }
    d->row[d->rows++] = r;
}

/* Which numbers of files are the user's. A sketch wins over the file around it. */
static bool own_files(cursor_t c, uint8_t *own)
{
    const char *names[256];
    int n = 1;
    while (c.p < c.end && *c.p) text(&c);                                    /* folders */
    c.p++;
    while (c.p < c.end && *c.p) { const char *s = text(&c); uleb(&c); uleb(&c); uleb(&c); if (n < 256) names[n++] = s; }
    bool sketch = false, any = false;
    for (int i = 1; i < n; i++) if (strstr(names[i], "sketch.ino")) sketch = true;
    for (int i = 1; i < n; i++) if ((own[i] = is_own(names[i]) && (!sketch || strstr(names[i], "sketch.ino")))) any = true;
    return any;
}

static void read_lines(dwarf_t *d, uint32_t at, uint8_t *own)
{
    cursor_t c = over(d->line, at);
    uint32_t length = number(&c, 4);
    if (length > (uint32_t)(c.end - c.p)) return;
    c.end = c.p + length;
    uint32_t version = number(&c, 2);
    if (version < 2 || version > 4) return;
    uint32_t head = number(&c, 4);
    const uint8_t *program = c.p + head;
    uint32_t least = number(&c, 1);
    if (version > 3) number(&c, 1);
    bool usual = number(&c, 1);
    int8_t base = (int8_t)number(&c, 1);
    uint32_t range = number(&c, 1), first = number(&c, 1);
    uint8_t args[256] = { 0 };
    for (uint32_t i = 1; i < first; i++) args[i] = (uint8_t)number(&c, 1);
    if (!own_files(c, own) || !range) return;
    c.p = program;
    uint32_t address = 0, file = 1, start = 0;
    int line = 1, from = d->rows;
    bool statement = usual, fresh = true;
    while (c.p < c.end) {
        uint32_t op = number(&c, 1);
        bool row = false, end = false;
        if (op >= first) { op -= first; address += op / range * least; line += base + (int)(op % range); row = true; }
        else switch (op) {
        case 0: {
            uint32_t n = (uint32_t)uleb(&c);
            const uint8_t *next = c.p + n;
            uint32_t sub = number(&c, 1);
            if (sub == 1) row = end = true;
            else if (sub == 2) address = number(&c, 4);
            if (next > c.end) return;
            c.p = next;
            break;
        }
        case 1: row = true; break;
        case 2: address += (uint32_t)uleb(&c) * least; break;
        case 3: line += (int)sleb(&c); break;
        case 4: file = (uint32_t)uleb(&c); break;
        case 6: statement = !statement; break;
        case 8: address += (255 - first) / range * least; break;
        case 9: address += number(&c, 2); break;
        default: for (int i = 0; i < args[op]; i++) uleb(&c); break;
        }
        if (!row) continue;
        if (fresh) { start = address; from = d->rows; fresh = false; }
        if (d->rows > from) d->row[d->rows - 1].to = address;
        if (!end) add_row(d, (dwarf_row_t){ address, address, file < 256 && own[file] ? line : 0, statement });
        else {
            if (!start) d->rows = from;                                      /* the linker left this function out */
            address = 0; file = 1; line = 1; statement = usual; fresh = true;
        }
    }
}

static int by_address(const void *a, const void *b) { const dwarf_row_t *x = a, *y = b; return x->from < y->from ? -1 : x->from > y->from; }

/* Rows without length go, and neighbours of the same line become one. The compiler often says in such a row that a statement
   begins, and repeats the line without that. */
static void tidy_rows(dwarf_t *d)
{
    int n = 0;
    for (int i = 0; i < d->rows; i++) {
        dwarf_row_t r = d->row[i];
        if (r.to <= r.from) continue;
        for (int k = i - 1; k >= 0 && d->row[k].from == r.from && d->row[k].to == r.from; k--) if (d->row[k].line == r.line && d->row[k].starts) r.starts = true;
        d->row[n++] = r;
    }
    if (n) qsort(d->row, (size_t)n, sizeof *d->row, by_address);
    d->rows = 0;
    for (int i = 0; i < n; i++) {
        dwarf_row_t *last = d->rows ? &d->row[d->rows - 1] : NULL, r = d->row[i];
        if (last && last->line == r.line && last->to == r.from && (!r.starts || last->starts)) last->to = r.to;
        else d->row[d->rows++] = r;
    }
}

bool dwarf_row(const dwarf_t *d, uint32_t pc, dwarf_row_t *row)
{
    int a = 0, b = d->rows - 1;
    while (a <= b) {
        int m = (a + b) / 2;
        if (pc < d->row[m].from) b = m - 1;
        else if (pc >= d->row[m].to) a = m + 1;
        else { *row = d->row[m]; return row->line > 0; }
    }
    return false;
}

static const die_t *function_at(const dwarf_t *d, uint32_t pc, const unit_t **unit)
{
    for (int k = 0; k < d->units; k++) for (int i = 0; i < d->unit[k].count; i++) {
        const die_t *e = &d->unit[k].die[i];
        if (e->tag == TAG_FUNCTION && e->low && covers(d, &d->unit[k], e, pc)) { *unit = &d->unit[k]; return e; }
    }
    return NULL;
}

const char *dwarf_function(const dwarf_t *d, uint32_t pc, uint32_t *from)
{
    const unit_t *u;
    const die_t *e = function_at(d, pc, &u);
    if (from) *from = e ? e->low : 0;
    return e ? name_of(u, e) : NULL;
}

/* The first line of a function sets up its stack. Its arguments can be read after that. */
uint32_t dwarf_body(const dwarf_t *d, uint32_t from)
{
    dwarf_row_t r, n;
    if (!dwarf_row(d, from, &r) || !dwarf_row(d, r.to, &n)) return from;
    const char *a = dwarf_function(d, from, NULL), *b = dwarf_function(d, r.to, NULL);
    return a == b ? r.to : from;
}

int dwarf_places(const dwarf_t *d, int *line, uint32_t *at, int max)
{
    int best = 0, n = 0;
    for (int i = 0; i < d->rows; i++) if (d->row[i].starts && d->row[i].line >= *line && (!best || d->row[i].line < best)) best = d->row[i].line;
    if (!best) return 0;
    *line = best;
    uint32_t last = 0;
    for (int i = 0; i < d->rows && n < max; i++) {
        if (!d->row[i].starts || d->row[i].line != best) continue;
        uint32_t from;
        bool known = dwarf_function(d, d->row[i].from, &from);                /* assembly has no functions */
        if (n && from == last) continue;                                      /* once in each function */
        last = from;
        at[n++] = known && from == d->row[i].from ? dwarf_body(d, from) : d->row[i].from;
    }
    return n;
}

/* ---------------- the stack ------------------------------------------------ */
typedef struct { int how; int32_t at; } rule_t;                               /* 0 unchanged, 1 saved at cfa + at, 2 in register `at` */
typedef struct { rule_t r[DWARF_REGS]; int cfa_reg; int32_t cfa_at; } rules_t;

static void rules_run(cursor_t c, rules_t *s, const rules_t *first, uint32_t code, int32_t data, uint32_t loc, uint32_t pc)
{
    static const int DEPTH = 8;
    rules_t kept[8];
    int depth = 0;
#define SET(reg, h, v) do { uint32_t q = (uint32_t)(reg); int32_t w = (int32_t)(v); if (q < DWARF_REGS) s->r[q] = (rule_t){ h, w }; } while (0)
    while (c.p < c.end) {
        uint32_t op = number(&c, 1), low = op & 0x3f;
        switch (op & 0xc0) {
        case 0x40: loc += low * code; if (loc > pc) return; continue;
        case 0x80: SET(low, 1, (int32_t)uleb(&c) * data); continue;
        case 0xc0: if (first && low < DWARF_REGS) s->r[low] = first->r[low]; continue;
        default: break;
        }
        switch (op) {
        case 0x00: break;
        case 0x01: loc = number(&c, 4); if (loc > pc) return; break;
        case 0x02: loc += number(&c, 1) * code; if (loc > pc) return; break;
        case 0x03: loc += number(&c, 2) * code; if (loc > pc) return; break;
        case 0x04: loc += number(&c, 4) * code; if (loc > pc) return; break;
        case 0x05: { uint32_t r = (uint32_t)uleb(&c); SET(r, 1, (int32_t)uleb(&c) * data); break; }
        case 0x06: { uint32_t r = (uint32_t)uleb(&c); if (first && r < DWARF_REGS) s->r[r] = first->r[r]; break; }
        case 0x07: case 0x08: SET(uleb(&c), 0, 0); break;
        case 0x09: { uint32_t r = (uint32_t)uleb(&c); SET(r, 2, uleb(&c)); break; }
        case 0x0a: if (depth < DEPTH) kept[depth++] = *s; break;
        case 0x0b: if (depth) *s = kept[--depth]; break;
        case 0x0c: s->cfa_reg = (int)uleb(&c); s->cfa_at = (int32_t)uleb(&c); break;
        case 0x0d: s->cfa_reg = (int)uleb(&c); break;
        case 0x0e: s->cfa_at = (int32_t)uleb(&c); break;
        case 0x11: { uint32_t r = (uint32_t)uleb(&c); SET(r, 1, (int32_t)sleb(&c) * data); break; }
        case 0x12: s->cfa_reg = (int)uleb(&c); s->cfa_at = (int32_t)sleb(&c) * data; break;
        case 0x13: s->cfa_at = (int32_t)sleb(&c) * data; break;
        default: return;
        }
    }
#undef SET
}

static uint32_t wide(const dwarf_t *d, const dwarf_frame_t *f, int reg)      /* a register that holds an address */
{
    if (reg < 0 || reg >= DWARF_REGS) return 0;
    return d->avr && reg < 32 ? (f->r[reg] & 0xff) | (f->r[reg + 1] & 0xff) << 8 : f->r[reg];
}

bool dwarf_unwind(const dwarf_t *d, dwarf_frame_t *f, dwarf_frame_t *caller, dwarf_read read, void *of)
{
    cursor_t c = over(d->frames, 0);
    f->cfa = 0;
    while (c.p + 8 < c.end) {
        uint32_t length = number(&c, 4);
        if (!length || length > (uint32_t)(c.end - c.p)) return false;
        cursor_t e = { c.p, c.p + length };
        c.p = e.end;
        uint32_t of_cie = number(&e, 4);
        if (of_cie == 0xffffffffu) continue;
        uint32_t from = number(&e, 4), size = number(&e, 4);
        if (!from || f->pc < from || f->pc >= from + size) continue;
        cursor_t i = over(d->frames, of_cie);
        uint32_t n = number(&i, 4);
        if (n > (uint32_t)(i.end - i.p)) return false;
        i.end = i.p + n;
        number(&i, 4);
        uint32_t version = number(&i, 1);
        if (*text(&i)) return false;
        if (version > 3) number(&i, 2);
        uint32_t code = (uint32_t)uleb(&i);
        int32_t data = (int32_t)sleb(&i);
        uint32_t back = version == 1 ? number(&i, 1) : (uint32_t)uleb(&i);
        rules_t first, now;
        memset(&first, 0, sizeof first);
        rules_run(i, &first, NULL, code, data, 0, 0xffffffffu);
        now = first;
        rules_run(e, &now, &first, code, data, from, f->pc);
        f->cfa = wide(d, f, now.cfa_reg) + (uint32_t)now.cfa_at;
        if (!caller) return true;
        *caller = *f;
        for (int k = 0; k < DWARF_REGS; k++) {
            if (now.r[k].how == 2) caller->r[k] = f->r[now.r[k].at % DWARF_REGS];
            if (now.r[k].how != 1) continue;
            uint32_t at = f->cfa + (uint32_t)now.r[k].at;
            caller->r[k] = d->avr ? read(of, at) : (uint32_t)read(of, at) | (uint32_t)read(of, at + 1) << 8 | (uint32_t)read(of, at + 2) << 16 | (uint32_t)read(of, at + 3) << 24;
        }
        if (back >= DWARF_REGS) return false;
        if (d->avr) {                                                          /* a call leaves the high byte lower, and counts words */
            if (now.r[back].how != 1) return false;
            uint32_t at = f->cfa + (uint32_t)now.r[back].at;
            uint32_t words = 0;
            for (uint32_t i = 0; i < d->call_bytes; i++) words = words << 8 | read(of, at + i);
            caller->pc = words * 2;
            caller->r[32] = f->cfa;
        } else { caller->pc = caller->r[back] & ~1u; caller->r[13] = f->cfa; }
        caller->cfa = 0;
        return caller->pc != 0;
    }
    return false;
}

/* ---------------- values --------------------------------------------------- */
typedef struct { bool ok, memory; uint32_t at; uint8_t bytes[64]; } value_t;      /* where it is, or itself */

typedef struct { const dwarf_t *d; const unit_t *u; const dwarf_frame_t *f; const die_t *function; dwarf_read read; void *of; sink_t *out; } view_t;

static value_t evaluate(const view_t *v, part_t e, int depth);

static uint32_t frame_base(const view_t *v, int depth)
{
    if (!v->function || !v->function->frame.at || depth > 2) return 0;
    value_t b = evaluate(v, v->function->frame, depth + 1);
    if (b.memory) return b.at;
    return (uint32_t)b.bytes[0] | (uint32_t)b.bytes[1] << 8 | (v->d->avr ? 0 : (uint32_t)b.bytes[2] << 16 | (uint32_t)b.bytes[3] << 24);
}

static value_t evaluate(const view_t *v, part_t e, int depth)
{
    value_t out = { false, false, 0, { 0 } };
    cursor_t c = { e.at, e.at + e.size };
    uint32_t s[16] = { 0 };
    int n = 0, filled = 0, reg = -1;
    bool pieces = false, itself = false;
    int width = v->d->avr ? 1 : 4;
    if (!e.size) return out;
#define PUSH(x) do { uint32_t q = (uint32_t)(x); if (n > 14) return out; s[n++] = q; } while (0)
#define NEED(k) do { if (n < (k)) return out; } while (0)
    while (c.p < c.end) {
        uint32_t op = number(&c, 1);
        if (op >= 0x30 && op <= 0x4f) { PUSH(op - 0x30); continue; }
        if (op >= 0x50 && op <= 0x6f) { reg = (int)op - 0x50; continue; }
        if (op >= 0x70 && op <= 0x8f) { if (!v->f) return out; int32_t at = (int32_t)sleb(&c); PUSH(wide(v->d, v->f, (int)op - 0x70) + (uint32_t)at); continue; }
        switch (op) {
        case 0x03: { uint32_t a = number(&c, 4); PUSH(v->d->avr && a < AVR_DATA ? a + DWARF_FLASH : v->d->avr ? a & 0xffff : a); break; }
        case 0x06: { NEED(1); uint32_t a = s[n - 1]; s[n - 1] = 0; for (int i = 0; i < (v->d->avr ? 2 : 4); i++) s[n - 1] |= (uint32_t)v->read(v->of, a + (uint32_t)i) << (8 * i); break; }
        case 0x08: PUSH(number(&c, 1)); break;
        case 0x09: PUSH((int8_t)number(&c, 1)); break;
        case 0x0a: PUSH(number(&c, 2)); break;
        case 0x0b: PUSH((int16_t)number(&c, 2)); break;
        case 0x0c: case 0x0d: PUSH(number(&c, 4)); break;
        case 0x10: PUSH(uleb(&c)); break;
        case 0x11: PUSH(sleb(&c)); break;
        case 0x12: NEED(1); PUSH(s[n - 1]); break;
        case 0x13: NEED(1); n--; break;
        case 0x14: NEED(2); PUSH(s[n - 2]); break;
        case 0x16: { NEED(2); uint32_t t = s[n - 1]; s[n - 1] = s[n - 2]; s[n - 2] = t; break; }
        case 0x1a: NEED(2); n--; s[n - 1] &= s[n]; break;
        case 0x1b: NEED(2); n--; if (!s[n]) return out; s[n - 1] = (uint32_t)((int32_t)s[n - 1] / (int32_t)s[n]); break;
        case 0x1c: NEED(2); n--; s[n - 1] -= s[n]; break;
        case 0x1e: NEED(2); n--; s[n - 1] *= s[n]; break;
        case 0x1f: NEED(1); s[n - 1] = 0u - s[n - 1]; break;
        case 0x20: NEED(1); s[n - 1] = ~s[n - 1]; break;
        case 0x21: NEED(2); n--; s[n - 1] |= s[n]; break;
        case 0x22: NEED(2); n--; s[n - 1] += s[n]; break;
        case 0x23: NEED(1); s[n - 1] += (uint32_t)uleb(&c); break;
        case 0x24: NEED(2); n--; s[n - 1] = s[n] < 32 ? s[n - 1] << s[n] : 0; break;
        case 0x25: NEED(2); n--; s[n - 1] = s[n] < 32 ? s[n - 1] >> s[n] : 0; break;
        case 0x26: NEED(2); n--; s[n - 1] = (uint32_t)((int32_t)s[n - 1] >> (s[n] < 31 ? s[n] : 31)); break;
        case 0x27: NEED(2); n--; s[n - 1] ^= s[n]; break;
        case 0x90: reg = (int)uleb(&c); break;
        case 0x91: { if (!v->f) return out; int32_t at = (int32_t)sleb(&c); PUSH(frame_base(v, depth) + (uint32_t)at); break; }
        case 0x92: { if (!v->f) return out; int r = (int)uleb(&c); int32_t at = (int32_t)sleb(&c); PUSH(wide(v->d, v->f, r) + (uint32_t)at); break; }
        case 0x93: {                                                           /* one piece of it */
            uint32_t size = (uint32_t)uleb(&c);
            if (filled + (int)size > (int)sizeof out.bytes || (reg < 0 && !n) || (reg >= 0 && !v->f)) return out;      /* a missing piece makes it unknown */
            for (uint32_t i = 0; i < size; i++) {
                if (reg >= 0) out.bytes[filled + (int)i] = (uint8_t)(v->f->r[(reg + (int)i / width) % DWARF_REGS] >> (8 * ((int)i % width)));
                else out.bytes[filled + (int)i] = itself ? (uint8_t)(i < 4 ? s[n - 1] >> (8 * i) : 0) : v->read(v->of, s[n - 1] + i);
            }
            filled += (int)size; pieces = true; reg = -1; n = 0; itself = false;
            break;
        }
        case 0x96: break;
        case 0x9c: if (!v->f) return out; PUSH(v->f->cfa); break;
        case 0x9e: { uint32_t size = (uint32_t)uleb(&c); if (size > sizeof out.bytes) return out; for (uint32_t i = 0; i < size; i++) out.bytes[i] = (uint8_t)number(&c, 1); out.ok = true; return out; }
        case 0x9f: itself = true; break;
        default: return out;                                                   /* such as the value at the entry of the function */
        }
    }
#undef PUSH
#undef NEED
    out.ok = true;
    if (pieces) return out;
    if (reg >= 0) {
        if (!v->f || reg >= DWARF_REGS) { out.ok = false; return out; }
        for (int i = 0; i < 8; i++) out.bytes[i] = (uint8_t)(v->f->r[(reg + i / width) % DWARF_REGS] >> (8 * (i % width)));
        return out;
    }
    if (!n) { out.ok = false; return out; }
    if (itself) { for (int i = 0; i < 4; i++) out.bytes[i] = (uint8_t)(s[n - 1] >> (8 * i)); if (s[n - 1] >> 31) memset(out.bytes + 4, 0xff, 4); return out; }
    out.memory = true;
    out.at = s[n - 1];
    return out;
}

static value_t locate(const view_t *v, const die_t *e)
{
    value_t none = { false, false, 0, { 0 } };
    if (e->where.at) return evaluate(v, e->where, 0);
    if (e->list && v->f) {
        cursor_t c = over(v->d->loc, e->list - 1);
        uint32_t base = v->u->low;
        while (c.p + 8 <= c.end) {
            uint32_t a = number(&c, 4), b = number(&c, 4);
            if (!a && !b) break;
            if (a == 0xffffffffu) { base = b; continue; }
            uint32_t size = number(&c, 2);
            if (v->f->pc >= base + a && v->f->pc < base + b) return evaluate(v, (part_t){ c.p, size }, 0);
            c.p += size < (uint32_t)(c.end - c.p) ? size : (uint32_t)(c.end - c.p);
        }
        return none;
    }
    if (e->has_value) { for (int i = 0; i < 8; i++) none.bytes[i] = (uint8_t)((uint64_t)e->value >> (8 * i)); none.ok = true; }
    return none;
}

static uint8_t byte_of(const view_t *v, const value_t *x, uint32_t i) { return x->memory ? v->read(v->of, x->at + i) : i < sizeof x->bytes ? x->bytes[i] : 0; }
static uint64_t bytes_of(const view_t *v, const value_t *x, uint32_t size) { uint64_t n = 0; for (uint32_t i = 0; i < size && i < 8; i++) n |= (uint64_t)byte_of(v, x, i) << (8 * i); return n; }
static value_t inside(const value_t *x, uint32_t by)
{
    value_t y = *x;
    if (x->memory) { y.at += by; return y; }
    memset(y.bytes, 0, sizeof y.bytes);
    if (by < sizeof x->bytes) memcpy(y.bytes, x->bytes + by, sizeof x->bytes - by);
    return y;
}

static const die_t *plain(const unit_t *u, uint32_t type)                      /* without typedef, const and volatile */
{
    const die_t *t = find(u, type);
    for (int i = 0; t && i < 16 && (t->tag == TAG_TYPEDEF || t->tag == TAG_CONST || t->tag == TAG_VOLATILE || t->tag == TAG_RESTRICT); i++) t = find(u, t->type);
    return t;
}

static void put_text(sink_t *out, const char *s) { for (; *s; s++) { if (*s == '"' || *s == '\\') put_c(out, '\\'); if ((unsigned char)*s >= 32) put_c(out, *s); } }

static void put_type(const view_t *v, uint32_t type, int depth)
{
    const die_t *t = find(v->u, type);
    if (!t) { put(v->out, "void"); return; }
    if (t->name) { put_text(v->out, t->name); return; }
    if (depth > 6) return;
    switch (t->tag) {
    case TAG_CONST: put(v->out, "const "); put_type(v, t->type, depth + 1); break;
    case TAG_VOLATILE: put(v->out, "volatile "); put_type(v, t->type, depth + 1); break;
    case TAG_RESTRICT: put_type(v, t->type, depth + 1); break;
    case TAG_POINTER: put_type(v, t->type, depth + 1); put(v->out, " *"); break;
    case TAG_REFERENCE: case TAG_RVALUE: put_type(v, t->type, depth + 1); put(v->out, " &"); break;
    case TAG_ARRAY: put_type(v, t->type, depth + 1); put(v->out, "[]"); break;
    case TAG_STRUCT: case TAG_CLASS: put(v->out, "struct"); break;
    case TAG_UNION: put(v->out, "union"); break;
    case TAG_ENUM: put(v->out, "enum"); break;
    default: put(v->out, "function"); break;
    }
}

static uint32_t size_in(const view_t *v, const die_t *t, int depth)
{
    if (!t || depth > 16) return 0;                                             /* a damaged file can have an array of itself */
    if (t->tag == TAG_POINTER || t->tag == TAG_REFERENCE || t->tag == TAG_RVALUE) return v->d->avr ? 2 : 4;
    if (t->tag != TAG_ARRAY || t->size) return t->size;
    uint32_t n = size_in(v, plain(v->u, t->type), depth + 1);
    for (const die_t *e = t + 1; e < v->u->die + t->end; e++) if (e->tag == TAG_SUBRANGE) n *= e->has_value ? (uint32_t)(e->value + 1) : 0;
    return n;
}
static uint32_t size_of(const view_t *v, const die_t *t) { return size_in(v, t, 0); }

static void put_char(sink_t *out, unsigned c)
{
    if (c == '"' || c == '\\') put_f(out, "\\%c", (int)c);
    else if (c == '\n') put(out, "\\\\n");
    else if (c == '\r') put(out, "\\\\r");
    else if (c == '\t') put(out, "\\\\t");
    else if (c < 32 || c > 126) put_f(out, "\\\\x%02x", c);
    else put_c(out, (int)c);
}

static bool is_char(const view_t *v, uint32_t type) { const die_t *t = plain(v->u, type); return t && t->tag == TAG_BASE && t->size == 1 && (t->encoding == 6 || (t->encoding == 8 && t->name && strstr(t->name, "char") && strcmp(t->name, "unsigned char"))); }

static void put_string(const view_t *v, const value_t *x, uint32_t max)
{
    put(v->out, "\\\"");
    uint32_t i = 0;
    for (; i < max && i < TEXT; i++) { unsigned c = byte_of(v, x, i); if (!c) break; put_char(v->out, c); }
    put(v->out, i == TEXT ? "…\\\"" : "\\\"");
}

/* "v": text, and "c": parts if it has some. */
static void put_value(const view_t *v, uint32_t type, value_t x, int depth);

static void put_entry(const view_t *v, const char *name, uint32_t type, const value_t *x, int depth, bool *first)
{
    if (!*first) put_c(v->out, ',');
    *first = false;
    put(v->out, "{\"n\":\""); put_text(v->out, name);
    put(v->out, "\",\"t\":\""); put_type(v, type, 0);
    put(v->out, "\",");
    if (x->ok) put_value(v, type, *x, depth); else put(v->out, "\"v\":null");
    put_c(v->out, '}');
}

static void put_members(const view_t *v, const die_t *t, const value_t *x, int depth, bool *first)
{
    for (const die_t *m = t + 1; m < v->u->die + t->end && !v->out->full; m = v->u->die + m->end) {
        if (m->tag == TAG_INHERIT) { const die_t *base = plain(v->u, m->type); value_t y = inside(x, (uint32_t)m->value); if (base && depth < DEEP) put_members(v, base, &y, depth + 1, first); continue; }
        if (m->tag != TAG_MEMBER || m->declared) continue;
        if (m->bits && m->bit >= 0) {
            uint64_t raw = 0;
            value_t y = { true, false, 0, { 0 } };
            uint32_t from = (uint32_t)m->bit / 8;
            for (uint32_t i = 0; i < 8; i++) raw |= (uint64_t)byte_of(v, x, from + i) << (8 * i);
            raw = raw >> (m->bit % 8) & (m->bits < 64 ? (1ull << m->bits) - 1 : ~0ull);
            const die_t *b = plain(v->u, m->type);
            if (b && (b->encoding == 5 || b->encoding == 6) && raw >> (m->bits - 1) & 1) raw |= ~0ull << m->bits;
            for (int i = 0; i < 8; i++) y.bytes[i] = (uint8_t)(raw >> (8 * i));
            put_entry(v, m->name ? m->name : "", m->type, &y, depth + 1, first);
            continue;
        }
        value_t y = inside(x, (uint32_t)m->value);
        put_entry(v, m->name ? m->name : "", m->type, &y, depth + 1, first);
    }
}

static void put_items(const view_t *v, const die_t *t, const die_t *dimension, value_t x, int depth)
{
    const die_t *end = v->u->die + t->end, *next = dimension + 1 < end && dimension[1].tag == TAG_SUBRANGE ? dimension + 1 : NULL;
    uint32_t count = dimension < end && dimension->has_value ? (uint32_t)(dimension->value + 1) : 0, one = size_of(v, plain(v->u, t->type));
    for (const die_t *e = next; e && e < end; e++) if (e->tag == TAG_SUBRANGE) one *= (uint32_t)(e->value + 1);
    put_f(v->out, "\"v\":\"%u items\",\"c\":[", (unsigned)count);
    for (uint32_t i = 0; i < count && i < ITEMS && !v->out->full; i++) {
        value_t y = inside(&x, i * one);
        put_f(v->out, "%s{\"n\":\"[%u]\",\"t\":\"\",", i ? "," : "", (unsigned)i);
        if (next) put_items(v, t, next, y, depth + 1); else put_value(v, t->type, y, depth + 1);
        put_c(v->out, '}');
    }
    put_c(v->out, ']');
}

static void put_value(const view_t *v, uint32_t type, value_t x, int depth)
{
    const die_t *t = plain(v->u, type);
    sink_t *out = v->out;
    if (!t) { put(out, "\"v\":null"); return; }
    uint64_t raw = bytes_of(v, &x, t->size);
    int64_t signed_ = t->size && t->size < 8 && raw >> (t->size * 8 - 1) & 1 ? (int64_t)(raw | ~0ull << (t->size * 8)) : (int64_t)raw;
    switch (t->tag) {
    case TAG_BASE:
        put(out, "\"v\":\"");
        if (t->encoding == 2) put(out, raw ? "true" : "false");
        else if (t->encoding == 4 && t->size == 4) { float f; uint32_t b = (uint32_t)raw; memcpy(&f, &b, 4); put_f(out, "%.7g", (double)f); }
        else if (t->encoding == 4 && t->size == 8) { double f; memcpy(&f, &raw, 8); put_f(out, "%.15g", f); }
        else if (t->encoding == 5 || t->encoding == 6) put_f(out, "%lld", (long long)signed_);
        else put_f(out, "%llu", (unsigned long long)raw);
        if (is_char(v, type)) { put(out, " '"); put_char(out, (unsigned)raw & 0xff); put_c(out, '\''); }
        put_c(out, '"');
        break;
    case TAG_ENUM: {
        const char *name = NULL;
        for (const die_t *e = t + 1; e < v->u->die + t->end; e++) if (e->tag == TAG_ENUMERATOR && (e->value == signed_ || (uint64_t)e->value == raw)) { name = e->name; break; }
        put_f(out, "\"v\":\"%s%s%lld%s\"", name ? name : "", name ? " (" : "", (long long)(name ? signed_ : (int64_t)raw), name ? ")" : "");
        break;
    }
    case TAG_POINTER: case TAG_REFERENCE: case TAG_RVALUE: {
        uint32_t at = (uint32_t)bytes_of(v, &x, v->d->avr ? 2 : 4);
        const die_t *to = plain(v->u, t->type);
        value_t y = { true, true, at, { 0 } };
        put_f(out, "\"v\":\"0x%0*x", v->d->avr ? 4 : 8, (unsigned)at);
        if (at && is_char(v, t->type)) { put_c(out, ' '); put_string(v, &y, TEXT); }
        put_c(out, '"');
        if (at && to && size_of(v, to) && !is_char(v, t->type) && depth < DEEP - 2) { bool first = true; put(out, ",\"c\":["); put_entry(v, "*", t->type, &y, depth + 1, &first); put_c(out, ']'); }
        break;
    }
    case TAG_STRUCT: case TAG_CLASS: case TAG_UNION: {
        put(out, "\"v\":\"\"");
        if (depth >= DEEP) break;
        bool first = true;
        put(out, ",\"c\":[");
        put_members(v, t, &x, depth, &first);
        put_c(out, ']');
        break;
    }
    case TAG_ARRAY: {
        const die_t *dimension = t + 1;
        if (is_char(v, t->type) && t->end - (uint32_t)(t - v->u->die) == 2) { put(out, "\"v\":\""); put_string(v, &x, (uint32_t)(dimension->value + 1)); put_c(out, '"'); break; }
        if (depth >= DEEP) { put(out, "\"v\":\"\""); break; }
        put_items(v, t, dimension, x, depth);
        break;
    }
    default: put_f(out, "\"v\":\"0x%llx\"", (unsigned long long)raw); break;
    }
}

/* Variables of the blocks around the pc. The inner ones come first: they hide outer ones of the same name. */
static void put_scope(view_t *v, const die_t *scope, int line, bool *first)
{
    for (const die_t *e = scope + 1; e < v->u->die + scope->end; e = v->u->die + e->end)
        if ((e->tag == TAG_BLOCK || e->tag == TAG_INLINED) && covers(v->d, v->u, e, v->f->pc)) put_scope(v, e, line, first);
    for (const die_t *e = scope + 1; e < v->u->die + scope->end; e = v->u->die + e->end) {
        if (e->tag != TAG_PARAMETER && e->tag != TAG_VARIABLE) continue;
        const char *name = name_of(v->u, e);
        const die_t *source = source_of(v->u, e);
        if (!*name || (e->tag == TAG_VARIABLE && source && source->line > line)) continue;       /* it does not exist yet */
        value_t x = locate(v, e);
        if (!x.ok && e->origin) { const die_t *o = find(v->u, e->origin); if (o) x = locate(v, o); }
        put_entry(v, name, type_of(v->u, e), &x, 0, first);
    }
}

void dwarf_locals(const dwarf_t *d, const dwarf_frame_t *f, dwarf_read read, void *of, sink_t *out)
{
    view_t v = { d, NULL, f, NULL, read, of, out };
    dwarf_row_t row = { 0, 0, 0, false };
    bool first = true;
    v.function = function_at(d, f->pc, &v.u);
    dwarf_row(d, f->pc, &row);
    put_c(out, '[');
    if (v.function) put_scope(&v, v.function, row.line, &first);
    put_c(out, ']');
}

void dwarf_globals(const dwarf_t *d, dwarf_read read, void *of, sink_t *out)
{
    bool first = true;
    put_c(out, '[');
    for (int k = 0; k < d->units; k++) if (d->unit[k].die) for (const die_t *e = d->unit[k].die + 1; e < d->unit[k].die + d->unit[k].count; e = d->unit[k].die + e->end) {
        view_t v = { d, &d->unit[k], NULL, NULL, read, of, out };
        if (e->tag != TAG_VARIABLE || !e->where.at) continue;
        const die_t *source = source_of(v.u, e);
        if (!source || source->file < 1 || source->file > 255 || !v.u->own[source->file]) continue;
        value_t x = locate(&v, e);
        if (x.ok && !(x.at & (DWARF_FLASH - 1))) continue;                                           /* the linker left it out */
        put_entry(&v, name_of(v.u, e), type_of(v.u, e), &x, 0, &first);
    }
    put_c(out, ']');
}

/* ---------------- file ----------------------------------------------------- */
static uint32_t le(const uint8_t *b, int n) { uint32_t v = 0; while (n--) v = v << 8 | b[n]; return v; }

static bool read_file(dwarf_t *d, const char *path)
{
    FILE *f = fopen(path, "rb");
    if (!f) return false;
    fseek(f, 0, SEEK_END);
    long n = ftell(f);
    rewind(f);
    d->file = n > 52 ? malloc((size_t)n) : NULL;
    d->size = d->file ? fread(d->file, 1, (size_t)n, f) : 0;
    fclose(f);
    return d->size > 52 && !memcmp(d->file, "\177ELF\1\1", 6);
}

static bool sections(dwarf_t *d)
{
    const uint8_t *b = d->file;
    uint32_t at = le(b + 32, 4), size = le(b + 46, 2), count = le(b + 48, 2), names = le(b + 50, 2);
    if (size < 40 || at > d->size || (uint64_t)count * size > d->size - at || names >= count) return false;
    const uint8_t *n = b + at + names * size;
    uint32_t text_at = le(n + 16, 4), text_size = le(n + 20, 4);
    if (text_at > d->size || text_size > d->size - text_at || !text_size || b[text_at + text_size - 1]) return false;
    struct { const char *name; part_t *to; } want[] = { { ".debug_info", &d->info }, { ".debug_abbrev", &d->abbrev }, { ".debug_line", &d->line }, { ".debug_str", &d->str },
        { ".debug_loc", &d->loc }, { ".debug_ranges", &d->ranges }, { ".debug_frame", &d->frames } };
    for (uint32_t i = 0; i < count; i++) {
        const uint8_t *s = b + at + i * size;
        uint32_t name = le(s, 4), from = le(s + 16, 4), bytes = le(s + 20, 4);
        if (name >= text_size || le(s + 4, 4) == 8 || from > d->size || bytes > d->size - from || le(s + 8, 4) & 0x800) continue;       /* 0x800: compressed */
        for (size_t k = 0; k < sizeof want / sizeof *want; k++) if (!strcmp((const char *)b + text_at + name, want[k].name)) *want[k].to = (part_t){ b + from, bytes };
    }
    return d->info.size && d->line.size && d->abbrev.size;
}

dwarf_t *dwarf_open(const char *elf)
{
    dwarf_t *d = calloc(1, sizeof *d);
    if (!d) return NULL;
    if (!read_file(d, elf) || !sections(d)) { dwarf_close(d); return NULL; }
    d->avr = le(d->file + 18, 2) == EM_AVR;
    d->call_bytes = (le(d->file + 36, 4) & 0x7f) == 6 ? 3 : 2;       /* avr6 */
    for (cursor_t c = over(d->info, 0); c.p + 11 < c.end; ) {
        uint32_t start = (uint32_t)(c.p - d->info.at), length = number(&c, 4);
        if (!length || length > (uint32_t)(c.end - c.p)) break;
        cursor_t e = { c.p, c.p + length };
        c.p = e.end;
        uint32_t version = number(&e, 2), abbrevs = number(&e, 4);
        if (version < 2 || version > 4 || number(&e, 1) != 4) continue;
        /* The first entry alone says which file it is. */
        cursor_t look = e, a = over(d->abbrev, abbrevs);
        uint32_t code = (uint32_t)uleb(&look), lines = 0xffffffffu;
        const char *name = "";
        while (a.p < a.end && uleb(&a) != code) { uleb(&a); number(&a, 1); while (a.p < a.end) { uint64_t x = uleb(&a), y = uleb(&a); if (!x && !y) break; } }
        uleb(&a); number(&a, 1);
        while (a.p < a.end) {
            uint32_t what = (uint32_t)uleb(&a), form = (uint32_t)uleb(&a);
            if (!what && !form) break;
            part_t block;
            const char *s = "";
            uint64_t v = attribute(d, &look, form, start, &block, &s);
            if (what == 0x03) name = s;
            if (what == 0x10) lines = (uint32_t)v;
        }
        if (!is_own(name) || lines == 0xffffffffu) continue;
        unit_t *u = realloc(d->unit, (size_t)(d->units + 1) * sizeof *u);
        if (!u) break;
        d->unit = u;
        u += d->units++;
        memset(u, 0, sizeof *u);
        read_unit(d, start, e, abbrevs, u);
        read_lines(d, lines, u->own);
    }
    tidy_rows(d);
    if (!d->rows) { dwarf_close(d); return NULL; }
    return d;
}

void dwarf_close(dwarf_t *d)
{
    if (!d) return;
    for (int i = 0; i < d->units; i++) free(d->unit[i].die);
    free(d->unit); free(d->row); free(d->file); free(d);
}

bool dwarf_is_avr(const dwarf_t *d) { return d->avr; }
