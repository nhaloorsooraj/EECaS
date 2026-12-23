/*
 * debug.c - see debug.h. The chip is held before the instruction at which it stops, so nothing of the line has run yet.
 */
#include "debug.h"
#include "dwarf.h"
#include "../avr/atmega.h"
#include <stdlib.h>
#include <string.h>

/* === CONTROL KNOBS === */
#define PLACES   256                  /* addresses of all breakpoints */
#define FRAMES   24                   /* functions that are shown */

struct debug {
    rp2040_t *e;
    dwarf_t  *d;
    struct { uint32_t at; } place[PLACES];
    int       places;
    uint64_t  seen;                   /* one bit for the low part of each address: most instructions need no search */
    int       core;                   /* that stopped last, and that is stepped */
    int       how;
    bool      any;                    /* no line to leave: stop at the first */
    uint32_t  passed[2];              /* the instruction to go on with, 1 = none */
    uint32_t  start, base, back, body;       /* of the step: pc, stack of the caller, where it goes on, where a called function begins */
    int       line, level;
};

static uint64_t bit(uint32_t pc) { return 1ull << (pc >> 1 & 63); }

static uint8_t read_byte(void *of, uint32_t at)
{
    rp2040_t *e = of;
    if (e->avr) return atmega_peek(e, at >= DWARF_FLASH, at & (DWARF_FLASH - 1));
    return (uint8_t)(bus_peek32(e, at & ~3u) >> (8 * (at & 3)));
}

static void frame_now(debug_t *g, int core, dwarf_frame_t *f)
{
    memset(f, 0, sizeof *f);
    if (g->e->avr) { f->pc = atmega_registers(g->e, f->r); return; }
    memcpy(f->r, g->e->core[core].r, sizeof g->e->core[core].r);
    f->pc = f->r[15];
}

static int level_now(debug_t *g, int core) { return g->e->avr ? atmega_level(g->e) : (int)g->e->core[core].ipsr; }

static bool stop(debug_t *g, int core, uint32_t pc)
{
    g->core = core;
    g->how = DEBUG_GO;
    g->any = false;
    g->body = 0;
    g->passed[core] = pc;
    return true;
}

/* Has the step reached its end? */
static bool stepped(debug_t *g, int core, uint32_t pc)
{
    dwarf_row_t row;
    if (pc == g->body) return true;
    if (g->how == DEBUG_OUT) {
        if (pc != g->back) return false;
        dwarf_frame_t f;
        frame_now(g, core, &f);
        if (f.r[g->e->avr ? 32 : 13] < g->base) return false;
        if (dwarf_row(g->d, pc, &row)) return true;
        g->how = DEBUG_INTO; g->any = true;                                   /* called by a library: on to the next line of the user */
        return false;
    }
    if (!dwarf_row(g->d, pc, &row) || row.from != pc || !row.starts) return false;
    if (!g->any) {
        dwarf_frame_t f;
        frame_now(g, core, &f);
        if (!dwarf_unwind(g->d, &f, NULL, read_byte, g->e)) return false;
        if (f.cfa < g->base && (g->how == DEBUG_OVER || (level_now(g, core) && level_now(g, core) != g->level))) return false;       /* called, or an interrupt */
        if (f.cfa == g->base && row.line == g->line && pc > g->start) return false;
    }
    uint32_t from;
    if (dwarf_function(g->d, pc, &from) && from == pc) {                      /* its arguments are not there yet */
        g->body = dwarf_body(g->d, pc);
        return g->body == pc;
    }
    return true;
}

static bool watch(rp2040_t *e, int core, uint32_t pc)
{
    debug_t *g = e->debug;
    if (g->passed[core] == pc) { g->passed[core] = 1; return false; }
    if (g->seen & bit(pc)) for (int i = 0; i < g->places; i++) if (g->place[i].at == pc) return stop(g, core, pc);
    if (g->how != DEBUG_GO && (core == g->core || g->any) && stepped(g, core, pc)) return stop(g, core, pc);
    return false;
}

static void arm(debug_t *g) { g->e->watch = g->places || g->how != DEBUG_GO ? watch : NULL; }

debug_t *debug_open(rp2040_t *e, const char *elf)
{
    dwarf_t *d = dwarf_open(elf);
    debug_t *g = d ? calloc(1, sizeof *g) : NULL;
    if (!g) { if (d) dwarf_close(d); return NULL; }
    g->e = e; g->d = d;
    debug_reset(g);
    return g;
}

void debug_close(debug_t *g)
{
    if (!g) return;
    g->e->watch = NULL; g->e->debug = NULL; g->e->held = false;
    dwarf_close(g->d);
    free(g);
}

void debug_reset(debug_t *g)
{
    g->how = DEBUG_GO; g->any = false; g->core = 0; g->body = 0;
    g->passed[0] = g->passed[1] = 1;
    g->e->held = false;
    arm(g);
}

int debug_break(debug_t *g, int line)
{
    uint32_t at[8];
    int n = dwarf_places(g->d, &line, at, 8);
    for (int i = 0; i < n && g->places < PLACES; i++) { g->place[g->places++].at = at[i]; g->seen |= bit(at[i]); }
    arm(g);
    return n ? line : 0;
}

void debug_clear(debug_t *g) { g->places = 0; g->seen = 0; arm(g); }

void debug_go(debug_t *g, int how)
{
    dwarf_frame_t f, caller;
    dwarf_row_t row;
    g->how = how;
    g->body = 0;
    g->any = false;
    if (how != DEBUG_GO) {
        frame_now(g, g->core, &f);
        bool known = g->e->held && dwarf_unwind(g->d, &f, &caller, read_byte, g->e);
        g->any = !known;
        g->start = f.pc;
        g->base = f.cfa;
        g->back = known ? caller.pc : 0;
        g->level = level_now(g, g->core);
        g->line = dwarf_row(g->d, f.pc, &row) ? row.line : 0;
        if (how == DEBUG_OUT && !known) g->how = DEBUG_INTO;
    }
    g->e->held = false;
    arm(g);
}

int debug_state(debug_t *g, int wanted, char *json, int max)
{
    dwarf_frame_t f, caller, shown;
    dwarf_row_t row;
    sink_t sink = { json, 0, (size_t)max, false }, *out = &sink;
    frame_now(g, g->core, &f);
    shown = f;
    dwarf_unwind(g->d, &shown, NULL, read_byte, g->e);
    put_f(out, "{\"held\":%s,\"core\":%d,\"line\":%d,\"stack\":[", g->e->held ? "true" : "false", g->core, dwarf_row(g->d, f.pc, &row) ? row.line : 0);
    int n = 0;
    for (int i = 0; i < FRAMES; i++) {
        /* A caller goes on after its call, which can be the next line already. */
        uint32_t pc = i ? f.pc - 1 : f.pc;
        const char *name = dwarf_function(g->d, pc, NULL);
        if (name) {
            put_f(out, "%s{\"f\":\"%s\",\"line\":%d}", n ? "," : "", name, dwarf_row(g->d, pc, &row) ? row.line : 0);
            if (n++ == wanted) { shown = f; if (i) shown.pc--; dwarf_unwind(g->d, &shown, NULL, read_byte, g->e); }
        }
        if (!dwarf_unwind(g->d, &f, &caller, read_byte, g->e) || caller.cfa == f.cfa || (caller.pc == f.pc && caller.r[13] == f.r[13] && !g->e->avr)) break;
        f = caller;
    }
    put(out, "],\"registers\":[");
    frame_now(g, g->core, &f);
    if (g->e->avr) {
        for (int i = 0; i < 32; i++) put_f(out, "[\"r%d\",\"%02x\"],", i, (unsigned)f.r[i]);
        put_f(out, "[\"SP\",\"%04x\"],[\"PC\",\"%04x\"],[\"SREG\",\"%02x\"]", (unsigned)f.r[32], (unsigned)f.pc, (unsigned)atmega_peek(g->e, false, 0x5f));
    } else {
        for (int i = 0; i < 13; i++) put_f(out, "[\"r%d\",\"%08x\"],", i, (unsigned)f.r[i]);
        put_f(out, "[\"SP\",\"%08x\"],[\"LR\",\"%08x\"],[\"PC\",\"%08x\"]", (unsigned)f.r[13], (unsigned)f.r[14], (unsigned)f.pc);
    }
    put(out, "],\"locals\":");
    dwarf_locals(g->d, &shown, read_byte, g->e, out);
    put(out, ",\"globals\":");
    dwarf_globals(g->d, read_byte, g->e, out);
    put_c(out, '}');
    return sink.full ? 0 : (int)sink.size;
}
