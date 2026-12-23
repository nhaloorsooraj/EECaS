/*
 * devices.c - displays wired to the emulated Pico, for the workbench.
 *
 * A display sees the same signals as a real one. Hardware I2C reaches it through the core's I2C target
 * callback; everything else (bit-banged I2C, the parallel LCD bus) through the pad levels. The core reports
 * every pad change to vcd_sample(); this library is built without vcd.c and provides that function itself.
 */
#include "devices.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* ---------------- SSD1306 / SH1106 (SSD1306 datasheet, 10.1) -------------- */
static int oled_args(uint8_t c)
{
    switch (c) {
    case 0x20: case 0x81: case 0x8d: case 0xa8: case 0xad: case 0xd3: case 0xd5: case 0xd9: case 0xda: case 0xdb: return 1;
    case 0x21: case 0x22: case 0xa3: return 2;
    case 0x26: case 0x27: return 6;
    case 0x29: case 0x2a: return 5;
    default: return 0;
    }
}

static void oled_command(dev_t_ *d, uint8_t c, const uint8_t *a)
{
    d->version++;
    if (c < 0x10) d->col = (d->col & 0xf0) | c;
    else if (c < 0x20) d->col = (d->col & 0x0f) | ((c & 0xf) << 4);
    else if (c == 0x20) d->mode = a[0] & 3;
    else if (c == 0x21) { d->col = d->col0 = a[0] & 127; d->col1 = a[1] & 127; }
    else if (c == 0x22) { d->page = d->page0 = a[0] & 7; d->page1 = a[1] & 7; }
    else if (c >= 0x40 && c < 0x80) d->start = c & 63;
    else if (c == 0xa0 || c == 0xa1) d->flip_x = c == 0xa0;
    else if (c == 0xa4 || c == 0xa5) d->all_on = c & 1;
    else if (c == 0xa6 || c == 0xa7) d->invert = c & 1;
    else if (c == 0xae || c == 0xaf) d->on = c & 1;
    else if (c >= 0xb0 && c < 0xb8) d->page = c & 7;
    else if (c == 0xc0 || c == 0xc8) d->flip_y = c == 0xc0;
    else if (c == 0xd3) d->offset = a[0] & 63;
}

static void oled_data(dev_t_ *d, uint8_t b)
{
    if (d->col < 132) d->ram[d->page][d->col] = b;
    d->version++;
    if (d->mode == 0) {                                  /* horizontal: along the page, then down */
        if (d->col++ >= d->col1) { d->col = d->col0; d->page = d->page >= d->page1 ? d->page0 : d->page + 1; }
    } else if (d->mode == 1) {                           /* vertical: down the column, then right */
        if (d->page >= d->page1) { d->page = d->page0; d->col = d->col >= d->col1 ? d->col0 : d->col + 1; }
        else d->page++;
    } else if (d->col < 131) d->col++;                   /* page mode: stays on the page */
}

static void oled_byte(dev_t_ *d, uint8_t b, bool first)
{
    if (first) { d->control = b; return; }               /* 0x80 bit: one byte, then another control byte */
    if (d->control < 0) { d->control = b; return; }
    if (d->control & 0x40) oled_data(d, b);
    else if (d->want) {
        d->arg[d->nargs++] = b;
        if (d->nargs == d->want) { d->want = 0; oled_command(d, d->cmd, d->arg); }
    } else {
        d->cmd = b; d->nargs = 0; d->want = oled_args(b);
        if (!d->want) oled_command(d, b, d->arg);
    }
    if (d->control & 0x80) d->control = -1;
}

static bool oled_pixel(dev_t_ *d, int x, int y)
{
    if (d->all_on) return true;
    if (d->flip_x) x = d->w - 1 - x;
    if (d->flip_y) y = d->h - 1 - y;
    y = (y + d->start + d->offset) & 63;
    return ((d->ram[y >> 3][(x + d->col_offset) % 132] >> (y & 7)) & 1) != d->invert;
}

/* ---------------- HD44780 (datasheet, table 6) --------------------------- */
static int lcd_step(dev_t_ *d, int ac, int by)           /* two-line DDRAM: 00-27 and 40-67 */
{
    if (d->to_cg) return (ac + by) & 63;
    if (!d->two_line) return (ac + by + 80) % 80;
    int i = ((ac & 0x40 ? 40 : 0) + (ac & 0x3f) + by + 80) % 80;
    return i < 40 ? i : 0x40 + i - 40;
}

static void lcd_exec(dev_t_ *d, bool rs, uint8_t b)
{
    d->version++;
    if (rs) {
        if (d->to_cg) d->cg[d->ac & 63] = b; else d->dd[d->ac & 127] = b;
        d->ac = lcd_step(d, d->ac, d->inc ? 1 : -1);
        if (d->autoshift && !d->to_cg) d->shift_x += d->inc ? 1 : -1;
    } else if (b & 0x80) { d->to_cg = false; d->ac = b & 127; }
    else if (b & 0x40) { d->to_cg = true; d->ac = b & 63; }
    else if (b & 0x20) { d->nibbles = !(b & 0x10); d->two_line = (b & 8) != 0; }
    else if (b & 0x10) {
        int by = b & 4 ? 1 : -1;
        if (b & 8) d->shift_x -= by; else d->ac = lcd_step(d, d->ac, by);
    }
    else if (b & 0x08) { d->on = (b & 4) != 0; d->cursor = (b & 2) != 0; d->blink = b & 1; }
    else if (b & 0x04) { d->inc = (b & 2) != 0; d->autoshift = b & 1; }
    else if (b & 0x03) {
        if (b & 1) { memset(d->dd, ' ', sizeof d->dd); d->inc = true; }
        d->to_cg = false; d->ac = d->shift_x = 0;
    }
}

/* E fell with this on the data lines */
static void lcd_strobe(dev_t_ *d, bool rs, bool rw, uint8_t b)
{
    if (rw) return;                                      /* reads (busy flag) are not answered */
    if (!d->nibbles) { d->high = -1; lcd_exec(d, rs, b); }
    else if (d->high < 0) d->high = b & 0xf0;
    else { b = (uint8_t)(d->high | b >> 4); d->high = -1; lcd_exec(d, rs, b); }
}

/* 5x7 characters 0x20-0x7f, one byte per column, top pixel in bit 0 */
static const uint8_t font[96][5] = {
    {0,0,0,0,0},{0,0,0x5f,0,0},{0,7,0,7,0},{0x14,0x7f,0x14,0x7f,0x14},{0x24,0x2a,0x7f,0x2a,0x12},{0x23,0x13,8,0x64,0x62},{0x36,0x49,0x55,0x22,0x50},{0,5,3,0,0},
    {0,0x1c,0x22,0x41,0},{0,0x41,0x22,0x1c,0},{0x14,8,0x3e,8,0x14},{8,8,0x3e,8,8},{0,0x50,0x30,0,0},{8,8,8,8,8},{0,0x60,0x60,0,0},{0x20,0x10,8,4,2},
    {0x3e,0x51,0x49,0x45,0x3e},{0,0x42,0x7f,0x40,0},{0x42,0x61,0x51,0x49,0x46},{0x21,0x41,0x45,0x4b,0x31},{0x18,0x14,0x12,0x7f,0x10},{0x27,0x45,0x45,0x45,0x39},{0x3c,0x4a,0x49,0x49,0x30},{1,0x71,9,5,3},
    {0x36,0x49,0x49,0x49,0x36},{6,0x49,0x49,0x29,0x1e},{0,0x36,0x36,0,0},{0,0x56,0x36,0,0},{8,0x14,0x22,0x41,0},{0x14,0x14,0x14,0x14,0x14},{0,0x41,0x22,0x14,8},{2,1,0x51,9,6},
    {0x32,0x49,0x79,0x41,0x3e},{0x7e,0x11,0x11,0x11,0x7e},{0x7f,0x49,0x49,0x49,0x36},{0x3e,0x41,0x41,0x41,0x22},{0x7f,0x41,0x41,0x22,0x1c},{0x7f,0x49,0x49,0x49,0x41},{0x7f,9,9,9,1},{0x3e,0x41,0x49,0x49,0x7a},
    {0x7f,8,8,8,0x7f},{0,0x41,0x7f,0x41,0},{0x20,0x40,0x41,0x3f,1},{0x7f,8,0x14,0x22,0x41},{0x7f,0x40,0x40,0x40,0x40},{0x7f,2,0xc,2,0x7f},{0x7f,4,8,0x10,0x7f},{0x3e,0x41,0x41,0x41,0x3e},
    {0x7f,9,9,9,6},{0x3e,0x41,0x51,0x21,0x5e},{0x7f,9,0x19,0x29,0x46},{0x46,0x49,0x49,0x49,0x31},{1,1,0x7f,1,1},{0x3f,0x40,0x40,0x40,0x3f},{0x1f,0x20,0x40,0x20,0x1f},{0x3f,0x40,0x38,0x40,0x3f},
    {0x63,0x14,8,0x14,0x63},{7,8,0x70,8,7},{0x61,0x51,0x49,0x45,0x43},{0,0x7f,0x41,0x41,0},{0x15,0x16,0x7c,0x16,0x15},{0,0x41,0x41,0x7f,0},{4,2,1,2,4},{0x40,0x40,0x40,0x40,0x40},
    {0,1,2,4,0},{0x20,0x54,0x54,0x54,0x78},{0x7f,0x48,0x44,0x44,0x38},{0x38,0x44,0x44,0x44,0x20},{0x38,0x44,0x44,0x48,0x7f},{0x38,0x54,0x54,0x54,0x18},{8,0x7e,9,1,2},{0xc,0x52,0x52,0x52,0x3e},
    {0x7f,8,4,4,0x78},{0,0x44,0x7d,0x40,0},{0x20,0x40,0x44,0x3d,0},{0x7f,0x10,0x28,0x44,0},{0,0x41,0x7f,0x40,0},{0x7c,4,0x18,4,0x78},{0x7c,8,4,4,0x78},{0x38,0x44,0x44,0x44,0x38},
    {0x7c,0x14,0x14,0x14,8},{8,0x14,0x14,0x18,0x7c},{0x7c,8,4,4,8},{0x48,0x54,0x54,0x54,0x20},{4,0x3f,0x44,0x40,0x20},{0x3c,0x40,0x40,0x20,0x7c},{0x1c,0x20,0x40,0x20,0x1c},{0x3c,0x40,0x30,0x40,0x3c},
    {0x44,0x28,0x10,0x28,0x44},{0xc,0x50,0x50,0x50,0x3c},{0x44,0x64,0x54,0x4c,0x44},{0,8,0x36,0x41,0},{0,0,0x7f,0,0},{0,0x41,0x36,8,0},{8,8,0x2a,0x1c,8},{8,0x1c,0x2a,8,8},
};

const uint8_t *font_column(int ch) { return font[ch < 0x20 || ch >= 0x80 ? 0 : ch - 0x20]; }

/* characters are 5x8 with one blank pixel between them */
static bool lcd_pixel(dev_t_ *d, int x, int y)
{
    int cx = x % 6, cy = y % 9, row = y / 9;
    if (cx == 5 || cy == 8) return false;
    static const int base[4] = { 0x00, 0x40, 0, 0x40 };
    int pos = x / 6 + (row >= 2 ? d->w / 6 : 0);          /* rows 3 and 4 continue rows 1 and 2 */
    int at = d->two_line ? base[row & 3] + (pos + d->shift_x % 40 + 40) % 40 : (pos + d->shift_x % 80 + 80) % 80;
    if (!d->two_line && (row & 1)) return false;
    if (d->cursor && !d->to_cg && at == d->ac && cy == 7) return true;
    if (d->blink && !d->to_cg && at == d->ac) return true;
    uint8_t ch = d->dd[at];
    if (ch < 16) return d->cg[(ch & 7) * 8 + cy] >> (4 - cx) & 1;
    if (ch == 0xff) return true;
    if (ch == 0xdf) return cy < 3 && cx > 0 && cx < 4 && !(cy == 1 && cx == 2);   /* degree sign */
    if (ch < 0x20 || ch >= 0x80) return false;
    return font[ch - 0x20][cx] >> cy & 1;
}

/* ---------------- I2C ---------------------------------------------------- */
static void i2c_byte(dev_t_ *d, uint8_t b, bool first)
{
    if (d->kind == OLED) { oled_byte(d, b, first); return; }
    bool fell = (d->port & 4) && !(b & 4);               /* PCF8574: RS RW E light D4-D7 */
    if (fell) lcd_strobe(d, d->port & 1, d->port & 2, d->port & 0xf0);
    if (((b >> 3) & 1) != d->light) { d->light = (b >> 3) & 1; d->version++; }
    d->port = b;
}

static bool i2c_hardware(void *ctx, uint8_t b, bool first)
{
    dev_t_ *d = ctx;
    gpio_t *g = &d->sys->gpio;
    if ((g->ctrl[d->sda] & 0x1f) != 3 || (g->ctrl[d->scl] & 0x1f) != 3) return false;
    i2c_byte(d, b, first);
    return true;
}

static void i2c_levels(dev_t_ *d, pins_t was, pins_t now)
{
    bool scl0 = was >> d->scl & 1, scl1 = now >> d->scl & 1, sda0 = was >> d->sda & 1, sda1 = now >> d->sda & 1;
    if (scl0 && scl1 && sda0 != sda1) {                  /* START or STOP */
        d->bits = sda1 ? -1 : 0; d->shift = 0; d->got_addr = false;
        return;
    }
    if (d->bits < 0) return;
    if (!scl0 && scl1 && !d->acking) { d->shift = (d->shift << 1 | sda1) & 0xff; d->bits++; }
    if (scl0 && !scl1) {
        if (d->acking) { d->acking = false; d->bits = 0; gpio_drive(d->sys, d->sda, 1); }
        else if (d->bits == 8) {
            if (!d->got_addr) {
                if (d->shift != d->addr << 1) { d->bits = -1; return; }      /* not us, or a read */
                d->got_addr = d->first = true;
            } else { i2c_byte(d, (uint8_t)d->shift, d->first); d->first = false; }
            d->acking = true;
            gpio_drive(d->sys, d->sda, 0);
        }
    }
}

/* ---------------- pad levels --------------------------------------------- */
void vcd_sample(vcd_t *v, uint64_t t, pins_t now)
{
    pins_t was = v->last;
    (void)t;
    v->last = now;
    if (((was ^ now) | (v->oe ^ v->sys->gpio.oe)) & v->pads) parts_settle(v);
    v->oe = v->sys->gpio.oe;
    logic_pads(v->sys);
    for (int i = 0; i < v->n; i++) {
        dev_t_ *d = &v->dev[i];
        if (d->kind == PART) continue;
        if (d->kind != LCD) { i2c_levels(d, was, now); continue; }
        if (!(was >> d->e & 1) || (now >> d->e & 1)) continue;
        uint8_t b = 0;
        for (int k = 0; k < 8; k++) if (d->d[k] >= 0) b |= (uint8_t)((was >> d->d[k] & 1) << k);
        lcd_strobe(d, was >> d->rs & 1, d->rw >= 0 && (was >> d->rw & 1), b);
    }
}
vcd_t *vcd_open(const char *path, uint32_t mask) { (void)path; (void)mask; return NULL; }
void vcd_close(vcd_t *v)
{
    for (int i = 0; v && i < v->n; i++) { free(v->dev[i].key); behaviour_free(v->dev[i].part); }
    if (v) icsim_free(v->sim);
    free(v);
}

/* ---------------- API ---------------------------------------------------- */
static bool gpio_ok(int p) { return p >= 0 && p < PINS; }

static bool parse(dev_t_ *d, const char *s)
{
    int *p = d->d;
    memset(d, 0, sizeof *d);
    memset(d->dd, ' ', sizeof d->dd);
    d->version = 1; d->bits = d->high = -1; d->inc = true;
    d->mode = 2; d->col1 = 127; d->page1 = 7; d->flip_x = d->flip_y = true;
    if (sscanf(s, "oled %x %d %d %d %d %d", &d->addr, &d->sda, &d->scl, &d->w, &d->h, &d->col_offset) == 6) {
        d->kind = OLED; d->light = true;
        return gpio_ok(d->sda) && gpio_ok(d->scl) && d->w > 0 && d->w <= 128 && d->h > 0 && d->h <= 64;
    }
    if (sscanf(s, "lcdi2c %x %d %d %d %d", &d->addr, &d->sda, &d->scl, &d->w, &d->h) == 5) {
        d->kind = LCD_I2C;
        if (!gpio_ok(d->sda) || !gpio_ok(d->scl)) return false;
    } else if (sscanf(s, "lcd %d %d %d %d %d %d %d %d %d %d %d %d %d", &d->rs, &d->rw, &d->e,
               p, p + 1, p + 2, p + 3, p + 4, p + 5, p + 6, p + 7, &d->w, &d->h) == 13) {
        d->kind = LCD; d->light = true;
        if (!gpio_ok(d->rs) || !gpio_ok(d->e) || d->rw >= PINS) return false;
        for (int k = 0; k < 8; k++) if (p[k] >= PINS) return false;
    } else return false;
    if (d->w < 1 || d->w > 40 || d->h < 1 || d->h > 4) return false;
    d->w *= 6; d->h *= 9;
    return true;
}

static bool has_pulls(dev_t_ *d) { return d->kind == OLED || d->kind == LCD_I2C; }

int emu_set_devices(emu_t *e, const char *lines)
{
    vcd_t *old = e->vcd, *v;
    for (int b = 0; b < 2; b++)
        for (int i = 0; i < I2C_DEVS; i++)
            if (e->i2c[b].dev[i].type == 3) { memset(&e->i2c[b].dev[i], 0, sizeof e->i2c[b].dev[i]); e->i2c[b].cur = -1; }
    for (int i = 0; old && i < old->n; i++)
        if (has_pulls(&old->dev[i])) { gpio_drive(e, old->dev[i].sda, -1); gpio_drive(e, old->dev[i].scl, -1); }
    for (int k = 0; old && k < old->nets; k++) if (old->net[k].gpio >= 0) gpio_drive(e, old->net[k].gpio, -1);
    e->vcd = NULL;
    if (!*lines || !(v = calloc(1, sizeof *v))) { vcd_close(old); scope_rewire(e); logic_rewire(e); return 0; }
    v->sys = e; v->last = e->gpio.level;
    while (*lines && v->n < MAX_DEV) {
        dev_t_ *d = &v->dev[v->n];
        size_t len = strcspn(lines, "\n");
        char *line = malloc(len + 1);
        memcpy(line, lines, len);
        line[len] = 0;
        lines += len + (lines[len] == '\n');
        bool ok, kept = false;
        if (!strncmp(line, "circuit ", 8)) { circuit_parse(v, old, line); free(line); continue; }
        if (!strncmp(line, "part ", 5)) ok = part_parse(v, old, d, line);
        else {
            for (int i = 0; old && i < old->n && !kept; i++)       /* the same display as before keeps its picture */
                if (old->dev[i].key && !strcmp(old->dev[i].key, line)) { *d = old->dev[i]; old->dev[i].key = NULL; kept = true; }
            ok = kept || parse(d, line);
            if (ok && !kept) { d->key = line; line = NULL; }
        }
        free(line);
        if (!ok) break;
        d->sys = e;
        v->n++;
        if (has_pulls(d)) { gpio_drive(e, d->sda, 1); gpio_drive(e, d->scl, 1); }     /* the module's pull-ups */
    }
    e->vcd = v;
    circuit_start(v, old);
    scope_rewire(e); logic_rewire(e);
    vcd_close(old);
    v->fresh = true;
    for (int i = 0; i < v->n; i++) {
        dev_t_ *d = &v->dev[i];
        if (d->kind == LCD || d->sda < 0 || d->scl < 0 || (d->sda & 1) || !(d->scl & 1) || ((d->sda ^ d->scl) & 2)) continue;
        int bus = d->sda >> 1 & 1;                       /* pins the hardware I2C can use */
        if (!i2c_attach(e, bus, 3, (uint8_t)d->addr)) continue;
        for (int k = 0; k < I2C_DEVS; k++) {
            i2c_dev_t *t = &e->i2c[bus].dev[k];
            if (t->type != 3 || t->ctx) continue;
            t->ctx = d;
            if (d->kind == PART) parts_attach(t); else t->on_write = i2c_hardware;
            break;
        }
    }
    return v->n;
}

/* The display itself works these pins; the caller's view of them is only updated now and then. */
bool emu_device_owns(emu_t *e, int pin)
{
    vcd_t *v = e->vcd;
    if (v && pin >= 0 && pin < PINS && (v->pads >> pin & 1)) return true;
    for (int i = 0; v && i < v->n; i++)
        if (has_pulls(&v->dev[i]) && (v->dev[i].sda == pin || v->dev[i].scl == pin)) return true;
    return false;
}

int emu_device_frame(emu_t *e, int i, uint32_t *version, int *w, int *h, int *flags, uint8_t *buf, int max)
{
    vcd_t *v = e->vcd;
    if (!v || i < 0 || i >= v->n) return 0;
    dev_t_ *d = &v->dev[i];
    if (d->kind == PART) return part_frame(d, version, w, h, flags, buf, max);
    int n = d->w * d->h;
    if (d->version == *version || n > max) return 0;
    *version = d->version; *w = d->w; *h = d->h;
    *flags = d->on | d->light << 1;
    memset(buf, 0, (size_t)n);
    if (d->on)
        for (int y = 0; y < d->h; y++)
            for (int x = 0; x < d->w; x++)
                if (d->kind == OLED ? oled_pixel(d, x, y) : lcd_pixel(d, x, y)) buf[y * d->w + x] = 255;
    return n;
}
