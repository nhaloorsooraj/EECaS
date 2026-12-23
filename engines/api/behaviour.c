/*
 * behaviour.c - what a custom part does, written in Lua.
 *
 * Each part has a Lua state of its own with only harmless functions: no files, no system, limited time and memory.
 * The lines outside functions run once, when the part is made, and say which function belongs to which event.
 * The description for users is app/help/behavior_language.md.
 */
#include "behaviour.h"
#include "../../thirdparty/lua/lauxlib.h"
#include "../../thirdparty/lua/lualib.h"
#include <ctype.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* === CONTROL KNOBS === */
#define MAX_RULES   200
#define MAX_AFTER   256
#define MAX_EVERY   32
#define MAX_INPUTS  32
#define MAX_MEMORY  (32u << 20)       /* bytes one part may use */
#define BUDGET      3000000           /* Lua instructions one event may take */
#define HOOK_STEP   10000             /* how often the budget is checked */

typedef struct { int event, pin, fn; } rule_t;
typedef struct { int fn, interval_fn; double interval, next; } every_t;
typedef struct { int fn; double when; } after_t;

struct behaviour {
    part_pin_t pin[MAX_PINS];
    char     name[MAX_PINS][32], plain[MAX_PINS][32];
    int      pins;
    lua_State *L;
    size_t   memory;
    int      steps;
    bool     running, loading;
    int      words;                   /* the table of pins and functions a program can use */
    rule_t   rule[MAX_RULES];
    int      rules;
    int      always[MAX_RULES], nalways;
    every_t  every[MAX_EVERY];
    int      everys;
    after_t  after[MAX_AFTER];
    int      afters;
    char     input[MAX_INPUTS][32];
    int      inputs;
    struct bus_pins i2c, spi, uart;
    int      address, address_fn, spi_mode;
    double   baud;
    uint8_t  tx[1024];
    int      tx_rd, tx_wr;
    int      byte, index, reply;
    double   now, supply;
    double   angle, angle_at, rpm, light;
    int      color, width, height;
    uint8_t *pixels;
    uint32_t version;
    char     text[128], error[160];
};

static behaviour_t *self(lua_State *L) { return *(behaviour_t **)lua_getextraspace(L); }

/* ---------------- running ------------------------------------------------- */
static void *allocate(void *ud, void *old, size_t was, size_t size)
{
    behaviour_t *b = ud;
    if (!old) was = 0;
    if (!size) { free(old); b->memory -= was; return NULL; }
    /* Outside lua_pcall a failure would end the whole emulator. */
    if (b->running && size > was && b->memory + size - was > MAX_MEMORY) return NULL;
    void *p = realloc(old, size);
    if (p) b->memory += size - was;
    return p;
}

static void on_steps(lua_State *L, lua_Debug *ar)
{
    if ((self(L)->steps += HOOK_STEP) < BUDGET) return;
    lua_getinfo(L, "l", ar);
    lua_pushfstring(L, "line:%d: this never ends. Use every() or after() to wait", ar->currentline);
    lua_error(L);
}

/* Lua reports "line:3: ...", the workbench looks for "line 3: ..." */
static void message(lua_State *L, char *out, size_t max)
{
    const char *s = lua_tostring(L, -1);
    if (!s) s = "unknown error";
    bool placed = !strncmp(s, "line:", 5);
    snprintf(out, max, "%s%s", placed ? "line " : "", placed ? s + 5 : s);
}

static bool call(behaviour_t *b, int args, int results)
{
    b->steps = 0;
    b->running = true;
    int bad = lua_pcall(b->L, args, results, 0);
    b->running = false;
    return !bad;
}

void behaviour_fail(behaviour_t *b, const char *why)
{
    if (!b->error[0]) snprintf(b->error, sizeof b->error, "%s", why);
    for (int i = 0; i < b->pins; i++) b->pin[i].drive = b->pin[i].pull = NAN;
    b->rpm = 0;
}

/* Calls a function of the program and leaves its result on the stack. */
static bool run(behaviour_t *b, int fn, int args, int first, int second)
{
    if (b->error[0]) return false;
    lua_rawgeti(b->L, LUA_REGISTRYINDEX, fn);
    if (args > 0) lua_pushinteger(b->L, first);
    if (args > 1) lua_pushinteger(b->L, second);
    if (call(b, args, 1)) return true;
    char why[sizeof b->error];
    message(b->L, why, sizeof why);
    lua_pop(b->L, 1);
    behaviour_fail(b, why);
    return false;
}

static double run_number(behaviour_t *b, int fn, const char *what)
{
    if (!run(b, fn, 0, 0, 0)) return 0;
    int ok;
    double v = lua_tonumberx(b->L, -1, &ok);
    lua_pop(b->L, 1);
    if (!ok || isnan(v)) { behaviour_fail(b, what); return 0; }
    return v;
}

/* ---------------- arguments ----------------------------------------------- */
static int64_t whole(double v) { return v != v ? 0 : v > 9e18 ? INT64_MAX : v < -9e18 ? INT64_MIN : (int64_t)v; }
static double num(lua_State *L, int i) { return luaL_checknumber(L, i); }
static int64_t integer(lua_State *L, int i) { return whole(luaL_checknumber(L, i)); }
static int give(lua_State *L, double v) { lua_pushnumber(L, v); return 1; }

static int function_at(lua_State *L, int i)
{
    luaL_checktype(L, i, LUA_TFUNCTION);
    lua_pushvalue(L, i);
    return luaL_ref(L, LUA_REGISTRYINDEX);
}

static part_pin_t *pin_at(lua_State *L, int i)
{
    if (!lua_islightuserdata(L, i)) luaL_argerror(L, i, "a pin is needed here, like CLK");
    return lua_touserdata(L, i);
}

static behaviour_t *setup(lua_State *L, const char *what)
{
    behaviour_t *b = self(L);
    if (!b->loading) luaL_error(L, "%s must stand outside of all functions", what);
    return b;
}

static part_pin_t *read_at(lua_State *L)
{
    if (self(L)->loading) luaL_error(L, "a pin can only be read inside a function, such as always(function() ... end)");
    return pin_at(L, 1);
}

/* ---------------- pins ---------------------------------------------------- */
static bool is_high(const part_pin_t *p) { return isnan(p->drive) ? p->high : p->drive > 1.5; }

static int pin_high(lua_State *L) { lua_pushboolean(L, is_high(read_at(L))); return 1; }
static int pin_low(lua_State *L) { lua_pushboolean(L, !is_high(read_at(L))); return 1; }
static int pin_set(lua_State *L)
{
    part_pin_t *p = pin_at(L, 1);
    if (!lua_isboolean(L, 2) && lua_type(L, 2) != LUA_TNUMBER) return luaL_argerror(L, 2, "true, false, 1 or 0 is needed here");
    bool high = lua_isboolean(L, 2) ? lua_toboolean(L, 2) : lua_tonumber(L, 2) != 0;
    p->drive = high ? self(L)->supply : 0;
    return 0;
}
static int pin_volts(lua_State *L)
{
    if (lua_gettop(L) > 1) { pin_at(L, 1)->drive = num(L, 2); return 0; }
    part_pin_t *p = read_at(L);
    return give(L, !isnan(p->drive) ? p->drive : isnan(p->volts) ? 0 : p->volts);
}
static int pin_release(lua_State *L) { pin_at(L, 1)->drive = NAN; return 0; }
static int pin_pullup(lua_State *L) { pin_at(L, 1)->pull = self(L)->supply; return 0; }
static int pin_duty(lua_State *L) { return give(L, read_at(L)->duty); }
static int pin_pulse(lua_State *L) { return give(L, read_at(L)->pulse); }
static int pin_period(lua_State *L) { return give(L, read_at(L)->period); }
static int pin_average(lua_State *L)
{
    part_pin_t *p = read_at(L);
    return give(L, p->duty > 0 && p->duty < 1 ? p->duty * p->top : isnan(p->volts) ? 0 : p->volts);
}
static const luaL_Reg pin_methods[] = {
    {"high", pin_high}, {"low", pin_low}, {"set", pin_set}, {"volts", pin_volts}, {"release", pin_release}, {"pullup", pin_pullup},
    {"duty", pin_duty}, {"pulse", pin_pulse}, {"period", pin_period}, {"average", pin_average}, {NULL, NULL} };

static int find_pin(behaviour_t *b, const char *s)
{
    for (int i = 0; i < b->pins; i++) if (!strcmp(b->name[i], s)) return i;
    int found = -1;                                      /* R/W as RW, CS# as CS, if only one pin fits */
    for (int i = 0; i < b->pins; i++) if (!strcmp(b->plain[i], s)) { if (found >= 0) return -1; found = i; }
    return found;
}
static int f_pin(lua_State *L)
{
    behaviour_t *b = self(L);
    int p = find_pin(b, luaL_checkstring(L, 1));
    if (p < 0) return luaL_error(L, "there is no pin '%s'", lua_tostring(L, 1));
    lua_pushlightuserdata(L, &b->pin[p]);
    return 1;
}

/* Pins as one number, the first pin is the lowest bit */
static int list_length(lua_State *L)
{
    luaL_checktype(L, 1, LUA_TTABLE);
    int n = (int)lua_rawlen(L, 1);
    if (n < 1 || n > 32) luaL_argerror(L, 1, "a list of 1 to 32 pins is needed, like {D0, D1}");
    return n;
}
static part_pin_t *list_pin(lua_State *L, int i)
{
    lua_rawgeti(L, 1, i);
    part_pin_t *p = pin_at(L, -1);
    lua_pop(L, 1);
    return p;
}
static int f_bits(lua_State *L)
{
    lua_Integer v = 0;
    if (self(L)->loading) return luaL_error(L, "bits() must stand inside a function");
    for (int i = list_length(L); i > 0; i--) v = v << 1 | is_high(list_pin(L, i));
    lua_pushinteger(L, v);
    return 1;
}
static int f_setbits(lua_State *L)
{
    int n = list_length(L);
    lua_Integer v = luaL_checkinteger(L, 2);
    for (int i = 1; i <= n; i++) list_pin(L, i)->drive = v >> (i - 1) & 1 ? self(L)->supply : 0;
    return 0;
}

/* ---------------- events -------------------------------------------------- */
static int add_rule(lua_State *L, int event, int pin, int arg, const char *what)
{
    behaviour_t *b = setup(L, what);
    if (b->rules == MAX_RULES) return luaL_error(L, "too many rules");
    int fn = function_at(L, arg);
    b->rule[b->rules++] = (rule_t){ event, pin, fn };
    return 0;
}
static int pin_rule(lua_State *L, int event, const char *what) { return add_rule(L, event, (int)(pin_at(L, 1) - self(L)->pin), 2, what); }
static int f_rises(lua_State *L) { return pin_rule(L, ON_RISE, "rises()"); }
static int f_falls(lua_State *L) { return pin_rule(L, ON_FALL, "falls()"); }
static int f_changes(lua_State *L) { return pin_rule(L, ON_CHANGE, "changes()"); }

static int f_always(lua_State *L)
{
    behaviour_t *b = setup(L, "always()");
    if (b->nalways == MAX_RULES) return luaL_error(L, "too many always() rules");
    int fn = function_at(L, 1);
    b->always[b->nalways++] = fn;
    return 0;
}
static int f_every(lua_State *L)
{
    behaviour_t *b = setup(L, "every()");
    if (b->everys == MAX_EVERY) return luaL_error(L, "too many every() rules");
    every_t e = { 0, LUA_NOREF, 0, 0 };
    if (lua_isfunction(L, 1)) e.interval_fn = function_at(L, 1); else e.interval = num(L, 1);
    e.fn = function_at(L, 2);
    b->every[b->everys++] = e;
    return 0;
}
static int f_after(lua_State *L)
{
    behaviour_t *b = self(L);
    double us = num(L, 1);
    if (b->afters == MAX_AFTER) return luaL_error(L, "too many after() calls are waiting");
    int fn = function_at(L, 2);
    b->after[b->afters++] = (after_t){ fn, b->now + (us > 0 ? us : 0) };
    return 0;
}
static int f_us(lua_State *L) { return give(L, num(L, 1)); }
static int f_ms(lua_State *L) { return give(L, num(L, 1) * 1e3); }
static int f_s(lua_State *L) { return give(L, num(L, 1) * 1e6); }
static int f_time(lua_State *L) { return give(L, self(L)->now); }

static int f_input(lua_State *L)
{
    behaviour_t *b = setup(L, "input()");
    const char *name = luaL_checkstring(L, 1);
    bool word = strlen(name) < 32 && (isalpha((unsigned char)*name) || *name == '_');
    for (const char *c = name; *c; c++) word = word && (isalnum((unsigned char)*c) || *c == '_');
    if (!word) return luaL_argerror(L, 1, "a name of letters, digits and _ is needed, at most 31");
    if (b->inputs == MAX_INPUTS) return luaL_error(L, "too many inputs");
    num(L, 3); num(L, 4);                                /* the workbench reads the range from the text */
    lua_pushvalue(L, lua_upvalueindex(1));
    lua_pushnumber(L, num(L, 2));
    lua_setfield(L, -2, name);                           /* refuses names that are taken */
    strcpy(b->input[b->inputs++], name);
    return 0;
}

/* ---------------- buses --------------------------------------------------- */
/* i2c(0x48, SDA, SCL): the table itself is argument 1, nil is a pin the part does not have */
static behaviour_t *bus(lua_State *L, struct bus_pins *(*of)(behaviour_t *), int count, const char *what)
{
    behaviour_t *b = setup(L, what);
    struct bus_pins *p = of(b);
    if (p->used) luaL_error(L, "this part already has this bus");
    p->used = true;
    for (int i = 0; i < 4; i++) p->pin[i] = i < count && !lua_isnoneornil(L, i + 3) ? (int)(pin_at(L, i + 3) - b->pin) : -1;
    return b;
}
static struct bus_pins *of_i2c(behaviour_t *b) { return &b->i2c; }
static struct bus_pins *of_spi(behaviour_t *b) { return &b->spi; }
static struct bus_pins *of_uart(behaviour_t *b) { return &b->uart; }

static int f_i2c(lua_State *L)
{
    behaviour_t *b = bus(L, of_i2c, 2, "i2c()");
    if (b->i2c.pin[0] < 0 || b->i2c.pin[1] < 0) return luaL_error(L, "write it like: i2c(0x48, SDA, SCL)");
    if (lua_isfunction(L, 2)) b->address_fn = function_at(L, 2); else b->address = (int)luaL_checkinteger(L, 2);
    return 0;
}
static int f_spi(lua_State *L)
{
    behaviour_t *b = bus(L, of_spi, 4, "spi()");
    b->spi_mode = (int)luaL_checkinteger(L, 2);
    if (b->spi_mode < 0 || b->spi_mode > 3) return luaL_error(L, "the SPI mode is 0, 1, 2 or 3");
    if (b->spi.pin[0] < 0 || (b->spi.pin[1] < 0 && b->spi.pin[2] < 0)) return luaL_error(L, "write it like: spi(0, SCK, MOSI, MISO, CS)");
    return 0;
}
static int f_uart(lua_State *L)
{
    behaviour_t *b = bus(L, of_uart, 2, "uart()");
    b->baud = num(L, 2);
    if (b->baud < 50 || b->baud > 4e6) return luaL_error(L, "the baud rate is not possible");
    if (b->uart.pin[0] < 0 && b->uart.pin[1] < 0) return luaL_error(L, "write it like: uart(9600, RX, TX)");
    return 0;
}
#define BUS_RULE(NAME, EVENT, USED, WORD, HOW) static int NAME(lua_State *L) { \
    if (!self(L)->USED.used) return luaL_error(L, "describe the bus first, like: " HOW); return add_rule(L, EVENT, -1, 1, WORD); }
BUS_RULE(i2c_starts, ON_I2C_START, i2c, "i2c.starts()", "i2c(0x48, SDA, SCL)")
BUS_RULE(i2c_receives, ON_I2C_RECEIVE, i2c, "i2c.receives()", "i2c(0x48, SDA, SCL)")
BUS_RULE(i2c_sends, ON_I2C_SEND, i2c, "i2c.sends()", "i2c(0x48, SDA, SCL)")
BUS_RULE(i2c_stops, ON_I2C_STOP, i2c, "i2c.stops()", "i2c(0x48, SDA, SCL)")
BUS_RULE(spi_starts, ON_SPI_START, spi, "spi.starts()", "spi(0, SCK, MOSI, MISO, CS)")
BUS_RULE(spi_receives, ON_SPI_RECEIVE, spi, "spi.receives()", "spi(0, SCK, MOSI, MISO, CS)")
BUS_RULE(spi_stops, ON_SPI_STOP, spi, "spi.stops()", "spi(0, SCK, MOSI, MISO, CS)")
BUS_RULE(uart_receives, ON_UART_RECEIVE, uart, "uart.receives()", "uart(9600, RX, TX)")

static void queue(lua_State *L, behaviour_t *b, int byte)
{
    if (b->tx_wr - b->tx_rd == (int)sizeof b->tx) luaL_error(L, "more than %d bytes are waiting to be sent", (int)sizeof b->tx);
    b->tx[b->tx_wr++ % sizeof b->tx] = (uint8_t)byte;
}
static int uart_send(lua_State *L)                       /* a byte or a text */
{
    behaviour_t *b = self(L);
    if (!b->uart.used) return luaL_error(L, "describe the bus first, like: uart(9600, RX, TX)");
    if (lua_type(L, 1) == LUA_TNUMBER) { queue(L, b, (int)(integer(L, 1) & 255)); return 0; }
    size_t n;
    const char *s = luaL_checklstring(L, 1, &n);
    for (size_t i = 0; i < n; i++) queue(L, b, (unsigned char)s[i]);
    return 0;
}

/* ---------------- what one sees ------------------------------------------- */
static double angle_now(behaviour_t *b) { return b->angle + b->rpm * 6e-6 * (b->now - b->angle_at); }
static int f_angle(lua_State *L) { return give(L, angle_now(self(L))); }
static int f_turn(lua_State *L) { behaviour_t *b = self(L); b->angle = num(L, 1); b->angle_at = b->now; b->rpm = 0; return 0; }
static int f_spin(lua_State *L)
{
    behaviour_t *b = self(L);
    double rpm = num(L, 1);
    if (rpm == b->rpm) return 0;
    b->angle = fmod(angle_now(b), 360); b->angle_at = b->now; b->rpm = rpm;
    return 0;
}
static int f_light(lua_State *L)
{
    behaviour_t *b = self(L);
    double v = lua_isboolean(L, 1) ? lua_toboolean(L, 1) : num(L, 1);
    b->light = fmax(0, fmin(1, v));
    b->color = lua_isnoneornil(L, 2) ? -1 : (int)integer(L, 2) & 0xffffff;
    return 0;
}
static int f_show(lua_State *L)
{
    behaviour_t *b = self(L);
    char out[sizeof b->text] = "";
    for (int i = 1, args = lua_gettop(L); i <= args; i++) {
        size_t n = strlen(out);
        const char *gap = n ? " " : "";
        if (lua_type(L, i) == LUA_TNUMBER) { double v = lua_tonumber(L, i); snprintf(out + n, sizeof out - n, "%s%.*g", gap, fabs(v) >= 1000 ? 9 : 4, v); }
        else { snprintf(out + n, sizeof out - n, "%s%s", gap, luaL_tolstring(L, i, NULL)); lua_pop(L, 1); }
    }
    strcpy(b->text, out);
    return 0;
}

static int f_screen(lua_State *L)
{
    behaviour_t *b = setup(L, "screen()");
    lua_Integer w = luaL_checkinteger(L, 1), h = luaL_checkinteger(L, 2);
    if (b->pixels) return luaL_error(L, "this part already has a screen");
    if (w < 1 || h < 1 || w > 640 || h > 480) return luaL_error(L, "a screen can have 1 x 1 to 640 x 480 pixels");
    b->width = (int)w; b->height = (int)h;
    b->pixels = calloc((size_t)(w * h), 3);
    return b->pixels ? 0 : luaL_error(L, "not enough memory");
}
static behaviour_t *painted(lua_State *L)
{
    behaviour_t *b = self(L);
    if (!b->pixels) luaL_error(L, "make a screen first, like: screen(128, 64)");
    b->version++;
    return b;
}
static void dot(behaviour_t *b, int64_t x, int64_t y, int64_t color)
{
    if (x < 0 || y < 0 || x >= b->width || y >= b->height) return;
    uint8_t *p = b->pixels + (y * b->width + x) * 3;
    p[0] = (uint8_t)(color >> 16); p[1] = (uint8_t)(color >> 8); p[2] = (uint8_t)color;
}
static void box(behaviour_t *b, double x, double y, double w, double h, int64_t color)
{
    int x0 = (int)fmax(fmin(x, b->width), 0), y0 = (int)fmax(fmin(y, b->height), 0), x1 = (int)fmin(fmax(x + w, 0), b->width), y1 = (int)fmin(fmax(y + h, 0), b->height);
    for (int j = y0; j < y1; j++) for (int i = x0; i < x1; i++) dot(b, i, j, color);
}
static int f_pixel(lua_State *L) { dot(painted(L), integer(L, 1), integer(L, 2), integer(L, 3)); return 0; }
static int f_fill(lua_State *L) { behaviour_t *b = painted(L); box(b, 0, 0, b->width, b->height, integer(L, 1)); return 0; }
static int f_rect(lua_State *L) { box(painted(L), num(L, 1), num(L, 2), num(L, 3), num(L, 4), integer(L, 5)); return 0; }
static int f_text(lua_State *L)
{
    behaviour_t *b = painted(L);
    size_t n;
    int64_t left = integer(L, 1), top = integer(L, 2), color = integer(L, 4);
    const char *s = luaL_checklstring(L, 3, &n);
    for (size_t k = 0; k < n && k < 640; k++) {
        const uint8_t *g = font_column((unsigned char)s[k]);
        for (int x = 0; x < 5; x++) for (int y = 0; y < 8; y++) if (g[x] >> y & 1) dot(b, left + (int64_t)k * 6 + x, top + y, color);
    }
    return 0;
}

/* ---------------- numbers -------------------------------------------------- */
static int give_int(lua_State *L, int64_t v) { lua_pushinteger(L, v); return 1; }
static int f_rgb(lua_State *L) { return give_int(L, (integer(L, 1) & 255) << 16 | (integer(L, 2) & 255) << 8 | (integer(L, 3) & 255)); }
static int f_rgb565(lua_State *L) { int64_t c = integer(L, 1); return give_int(L, ((c >> 11 & 31) * 255 / 31) << 16 | ((c >> 5 & 63) * 255 / 63) << 8 | (c & 31) * 255 / 31); }
static int f_bit(lua_State *L) { int64_t v = integer(L, 1), n = integer(L, 2); return give_int(L, n < 0 || n > 62 ? 0 : v >> n & 1); }
static int f_bcd(lua_State *L) { int64_t c = integer(L, 1); return give_int(L, (c / 10 % 10) << 4 | c % 10); }
static int f_round(lua_State *L) { return give_int(L, whole(floor(num(L, 1) + 0.5))); }
static int f_clamp(lua_State *L) { double x = num(L, 1), low = num(L, 2), high = num(L, 3); return give(L, x < low ? low : x > high ? high : x); }
static int f_map(lua_State *L)
{
    double x = num(L, 1), a = num(L, 2), b = num(L, 3), c = num(L, 4), d = num(L, 5);
    if (a == b) return luaL_error(L, "map() needs two different numbers for the range");
    return give(L, c + (x - a) * (d - c) / (b - a));
}
static int f_signed(lua_State *L)
{
    int64_t v = integer(L, 1), bits = integer(L, 2);
    if (bits < 1 || bits > 62) return luaL_argerror(L, 2, "1 to 62 bits");
    v &= (1ll << bits) - 1;
    return give_int(L, v >> (bits - 1) ? v - (1ll << bits) : v);
}

static const luaL_Reg words[] = {
    {"pin", f_pin}, {"bits", f_bits}, {"setbits", f_setbits}, {"rises", f_rises}, {"falls", f_falls}, {"changes", f_changes}, {"always", f_always},
    {"every", f_every}, {"after", f_after}, {"us", f_us}, {"ms", f_ms}, {"s", f_s}, {"time", f_time}, {"angle", f_angle}, {"turn", f_turn},
    {"spin", f_spin}, {"light", f_light}, {"show", f_show}, {"screen", f_screen}, {"pixel", f_pixel}, {"fill", f_fill}, {"rect", f_rect},
    {"text", f_text}, {"rgb", f_rgb}, {"rgb565", f_rgb565}, {"bit", f_bit}, {"bcd", f_bcd}, {"round", f_round}, {"clamp", f_clamp},
    {"map", f_map}, {"signed", f_signed}, {NULL, NULL} };
static const luaL_Reg i2c_words[] = { {"starts", i2c_starts}, {"receives", i2c_receives}, {"sends", i2c_sends}, {"stops", i2c_stops}, {NULL, NULL} };
static const luaL_Reg spi_words[] = { {"starts", spi_starts}, {"receives", spi_receives}, {"stops", spi_stops}, {NULL, NULL} };
static const luaL_Reg uart_words[] = { {"receives", uart_receives}, {"send", uart_send}, {NULL, NULL} };

/* ---------------- the box a program lives in -------------------------------- */
static int missing(lua_State *L)
{
    return luaL_error(L, "'%s' has no value yet. Check the spelling, or set it first", luaL_tolstring(L, 2, NULL));
}
static int protect(lua_State *L)                         /* a new global name */
{
    lua_pushvalue(L, 2);
    int type = lua_rawget(L, lua_upvalueindex(1));
    const char *name = luaL_tolstring(L, 2, NULL);
    if (type == LUA_TLIGHTUSERDATA) return luaL_error(L, "%s is a pin: write %s:set(...)", name, name);
    if (type != LUA_TNIL) return luaL_error(L, "'%s' has a meaning of its own, choose another name", name);
    lua_settop(L, 3);
    lua_rawset(L, 1);
    return 0;
}

static void add_bus(lua_State *L, const char *name, const luaL_Reg *fields, lua_CFunction describe)
{
    lua_newtable(L);
    luaL_setfuncs(L, fields, 0);
    lua_createtable(L, 0, 1);
    lua_pushcfunction(L, describe);
    lua_setfield(L, -2, "__call");
    lua_setmetatable(L, -2);
    lua_setfield(L, -2, name);
}

/* Leaves the table with the program's own globals on the stack. */
static void make_box(behaviour_t *b)
{
    lua_State *L = b->L;
    static const char *safe[] = { "assert", "error", "ipairs", "next", "pairs", "select", "tonumber", "tostring", "type", NULL };
    /* These can run for hours inside one call, where the budget is not checked. */
    static const char *no_string[] = { "dump", "find", "match", "gmatch", "gsub", "pack", "unpack", "packsize", NULL };
    luaL_requiref(L, "_G", luaopen_base, 1);
    luaL_requiref(L, LUA_MATHLIBNAME, luaopen_math, 1);
    luaL_requiref(L, LUA_STRLIBNAME, luaopen_string, 1);
    for (int i = 0; no_string[i]; i++) { lua_pushnil(L); lua_setfield(L, -2, no_string[i]); }
    luaL_requiref(L, LUA_TABLIBNAME, luaopen_table, 1);
    lua_pushnil(L); lua_setfield(L, -2, "move");
    lua_settop(L, 0);

    lua_newtable(L);                                     /* 1: the words */
    for (int i = 0; safe[i]; i++) { lua_getglobal(L, safe[i]); lua_setfield(L, 1, safe[i]); }
    static const char *libs[] = { LUA_MATHLIBNAME, LUA_STRLIBNAME, LUA_TABLIBNAME };
    for (int i = 0; i < 3; i++) { lua_getglobal(L, libs[i]); lua_setfield(L, 1, libs[i]); }
    luaL_setfuncs(L, words, 0);
    add_bus(L, "i2c", i2c_words, f_i2c);
    add_bus(L, "spi", spi_words, f_spi);
    add_bus(L, "uart", uart_words, f_uart);
    for (int i = 0; i < b->pins; i++) {
        const char *names[] = { b->plain[i], b->name[i] };
        for (int k = 0; k < 2; k++) { int p = find_pin(b, names[k]); if (p >= 0) { lua_pushlightuserdata(L, &b->pin[p]); lua_setfield(L, 1, names[k]); } }
    }
    lua_createtable(L, 0, 1);
    lua_pushcfunction(L, missing); lua_setfield(L, -2, "__index");
    lua_setmetatable(L, 1);
    lua_pushvalue(L, 1);
    b->words = luaL_ref(L, LUA_REGISTRYINDEX);

    lua_newtable(L);                                     /* 2: the program's own names */
    lua_pushvalue(L, 2); lua_pushcclosure(L, f_input, 1); lua_setfield(L, 1, "input");
    lua_createtable(L, 0, 2);
    lua_pushvalue(L, 1); lua_setfield(L, -2, "__index");
    lua_pushvalue(L, 1); lua_pushcclosure(L, protect, 1); lua_setfield(L, -2, "__newindex");
    lua_setmetatable(L, 2);

    lua_pushlightuserdata(L, b);                         /* all light userdata of this state are pins */
    lua_createtable(L, 0, 2);
    luaL_newlib(L, pin_methods); lua_setfield(L, -2, "__index");
    lua_pushliteral(L, "pin"); lua_setfield(L, -2, "__name");
    lua_setmetatable(L, -2);
    lua_pop(L, 1);
    luaL_dostring(L, "math.randomseed(1)");              /* every run gives the same */
    lua_settop(L, 2);
}

/* ---------------- mistakes that Lua finds too late or never ----------------- */
typedef struct { const char *s; int len, line; char kind; } token_t;   /* kind: n name, k keyword, s text, o other */

static bool is(const token_t *t, const char *s) { return t->kind != 's' && (int)strlen(s) == t->len && !memcmp(t->s, s, (size_t)t->len); }
static bool any(const token_t *t, const char *const *list) { for (; *list; list++) if (is(t, *list)) return true; return false; }

static const char *skip_long(const char *s, int *line)   /* [[ ]] and [==[ ]==], NULL if it is none */
{
    int level = 0;
    const char *p = s + 1;
    while (*p == '=') { p++; level++; }
    if (*p != '[') return NULL;
    for (; *p; p++) {
        if (*p == '\n') (*line)++;
        if (*p != ']') continue;
        int k = 1;
        while (p[k] == '=') k++;
        if (k == level + 1 && p[k] == ']') return p + k + 1;
    }
    return p;
}

static token_t *read_tokens(const char *s, int *count)
{
    static const char *keywords[] = { "and", "break", "do", "else", "elseif", "end", "false", "for", "function", "goto", "if", "in", "local", "nil", "not", "or",
        "repeat", "return", "then", "true", "until", "while", NULL };
    token_t *t = calloc(strlen(s) + 4, sizeof *t);       /* ends and starts with an empty one */
    int n = 1, line = 1;
    while (t && *s) {
        const char *a = s, *end;
        if (*s == '\n') { line++; s++; continue; }
        if (isspace((unsigned char)*s)) { s++; continue; }
        if (s[0] == '-' && s[1] == '-') {
            if (s[2] == '[' && (end = skip_long(s + 2, &line))) s = end; else while (*s && *s != '\n') s++;
            continue;
        }
        token_t *k = &t[n++];
        k->line = line; k->kind = 'o';
        if (*s == '[' && (end = skip_long(s, &line))) { k->kind = 's'; s = end; }
        else if (*s == '"' || *s == '\'') {
            for (s++; *s && *s != *a; s++) if (*s == '\\' && s[1]) s++;
            s += *s != 0; k->kind = 's';
        }
        else if (isalpha((unsigned char)*s) || *s == '_') { while (isalnum((unsigned char)*s) || *s == '_') s++; k->kind = 'n'; }
        else if (isdigit((unsigned char)*s)) while (isalnum((unsigned char)*s) || (*s == '.' && s[1] != '.')) s++;
        else if (*s == '.') while (*s == '.') s++;
        else s += (strchr("=~<>", s[0]) && s[1] == '=') || (strchr("/<>:", s[0]) && s[1] == s[0]) ? 2 : 1;
        k->s = a; k->len = (int)(s - a);
        if (k->kind == 'n' && any(k, keywords)) k->kind = 'k';
    }
    *count = n;
    return t;
}

static bool same(const token_t *a, const token_t *b) { return a->len == b->len && !memcmp(a->s, b->s, (size_t)a->len); }
static bool member(const token_t *t) { return is(t - 1, ".") || is(t - 1, ":") || is(t - 1, "::") || is(t - 1, "goto"); }

/* A pin is never false, so `if CLK then` would always run. And a misspelled name in a rule shows only when the rule runs. */
static bool look_over(behaviour_t *b, const char *code, char *err, int max)
{
    static const char *const before[] = { "if", "elseif", "while", "until", "not", "and", "or", "==", "~=", "<", ">", "<=", ">=", "+", "-", "*", "/", "//", "%", "&", "|", "^", "..", "<<", ">>", NULL };
    static const char *const behind[] = { "then", "and", "or", "==", "~=", "<", ">", "<=", ">=", "+", "-", "*", "/", "//", "%", "&", "|", "^", "..", "<<", ">>", NULL };
    int n, names = 0;
    token_t *t = read_tokens(code, &n), *known = t ? calloc((size_t)n, sizeof *t) : NULL;
    if (!known) { free(t); snprintf(err, (size_t)max, "not enough memory"); return false; }
    for (int i = 1; i < n; i++) {                        /* names the program makes */
        if (is(&t[i], "=") && t[i - 1].kind == 'n') for (int k = i - 1; k > 0 && t[k].kind == 'n'; k -= 2) { known[names++] = t[k]; if (!is(&t[k - 1], ",")) break; }
        else if (is(&t[i], "local") || is(&t[i], "for")) for (int k = i + 1; t[k].kind == 'n'; k += 2) { known[names++] = t[k]; if (!is(&t[k + 1], ",")) break; }
        else if (is(&t[i], "function")) {
            int k = i + 1;
            if (t[k].kind == 'n') known[names++] = t[k++];
            if (is(&t[k], "(")) for (k++; t[k].kind == 'n' && names < n; k += 2) known[names++] = t[k];
        }
        else if (is(&t[i], "input") && is(&t[i + 1], "(") && t[i + 2].kind == 's') { known[names] = t[i + 2]; known[names].s++; known[names++].len -= 2; }
        if (names > n - 2) break;
    }
    bool ok = true;
    lua_rawgeti(b->L, LUA_REGISTRYINDEX, b->words);
    for (int i = 1; ok && i < n; i++) {
        if (t[i].kind != 'n' || member(&t[i])) continue;
        bool own = false;
        for (int k = 0; k < names && !own; k++) own = same(&t[i], &known[k]);
        lua_pushlstring(b->L, t[i].s, (size_t)t[i].len);
        int type = lua_rawget(b->L, -2);
        lua_pop(b->L, 1);
        const token_t *next = &t[i + 1];
        const char *why = NULL;
        if (type == LUA_TLIGHTUSERDATA) {
            if (is(next, "=") && !is(&t[i - 1], "{") && !is(&t[i - 1], ",")) why = is(&t[i - 1], "local") ? "%.*s is a pin, choose another name" : "%.*s is a pin: write %.*s:set(...)";
            else if (!own && !is(next, ":") && !is(next, ".") && (any(&t[i - 1], before) || any(next, behind))) why = "%.*s is a pin: write %.*s:high() to read it";
        } else if (type == LUA_TNIL && !own) why = "'%.*s' is not a pin or a variable";
        if (!why) continue;
        int used = snprintf(err, (size_t)max, "line %d: ", t[i].line);
        snprintf(err + used, (size_t)(max - used), why, t[i].len, t[i].s, t[i].len, t[i].s);
        ok = false;
    }
    lua_pop(b->L, 1);
    free(t); free(known);
    return ok;
}

/* ---------------- what the owner calls ------------------------------------- */
behaviour_t *behaviour_new(const char *names, const char *code, double supply, char *err, int max)
{
    behaviour_t *b = calloc(1, sizeof *b);
    if (!b) { snprintf(err, (size_t)max, "not enough memory"); return NULL; }
    while (*names && b->pins < MAX_PINS) {
        size_t len = strcspn(names, "\n");
        snprintf(b->name[b->pins], 32, "%.*s", (int)len, names);
        int k = 0;
        for (char *c = b->name[b->pins]; *c; c++) if (isalnum((unsigned char)*c) || *c == '_') b->plain[b->pins][k++] = *c;
        b->pin[b->pins++].net = -1;
        names += len + (names[len] == '\n');
    }
    for (int i = 0; i < b->pins; i++) b->pin[i].drive = b->pin[i].pull = b->pin[i].volts = NAN;
    b->color = -1; b->version = 1; b->supply = supply; b->address_fn = LUA_NOREF;
    b->L = lua_newstate(allocate, b);
    if (!b->L) { free(b); snprintf(err, (size_t)max, "not enough memory"); return NULL; }
    *(behaviour_t **)lua_getextraspace(b->L) = b;
    make_box(b);
    lua_sethook(b->L, on_steps, LUA_MASKCOUNT, HOOK_STEP);
    bool ok = luaL_loadbufferx(b->L, code, strlen(code), "=line", "t") == LUA_OK;
    if (ok) {
        if (!look_over(b, code, err, max)) { behaviour_free(b); return NULL; }
        lua_pushvalue(b->L, 2);
        lua_setupvalue(b->L, -2, 1);                     /* its globals */
        b->loading = true;
        ok = call(b, 0, 0);
        b->loading = false;
    }
    if (!ok) { message(b->L, err, (size_t)max); behaviour_free(b); return NULL; }
    return b;                                            /* the table with its globals stays on the stack at 2 */
}

void behaviour_free(behaviour_t *b)
{
    if (!b) return;
    lua_close(b->L);
    free(b->pixels);
    free(b);
}

part_pin_t *behaviour_pins(behaviour_t *b, int *count) { *count = b->pins; return b->pin; }
void behaviour_set_time(behaviour_t *b, double now) { b->now = now; }
void behaviour_follow(behaviour_t *b) { for (int i = 0; i < b->nalways; i++) if (run(b, b->always[i], 0, 0, 0)) lua_pop(b->L, 1); }

static double interval(behaviour_t *b, every_t *e)
{
    return fmax(e->interval_fn == LUA_NOREF ? e->interval : run_number(b, e->interval_fn, "the time of every() must be a number"), 0.1);
}

void behaviour_start(behaviour_t *b, double now)
{
    b->now = b->angle_at = now;
    for (int i = 0; i < b->afters; i++) b->after[i].when += now;       /* counted from 0 while loading */
    for (int i = 0; i < b->everys; i++) b->every[i].next = now + interval(b, &b->every[i]);
    behaviour_follow(b);
}

void behaviour_fire(behaviour_t *b, int event, int pin)
{
    int args = event == ON_I2C_RECEIVE || event == ON_SPI_RECEIVE || event == ON_UART_RECEIVE ? 2 : event == ON_I2C_SEND ? 1 : 0;
    bool replies = event == ON_I2C_SEND || event == ON_SPI_START || event == ON_SPI_RECEIVE;
    if (replies) b->reply = 0;
    for (int i = 0; i < b->rules; i++) {
        if (b->rule[i].event != event || b->rule[i].pin != pin) continue;
        if (!run(b, b->rule[i].fn, args, args > 1 ? b->byte : b->index, b->index)) return;
        if (replies && !lua_isnil(b->L, -1)) {
            int ok;
            double v = lua_tonumberx(b->L, -1, &ok);
            if (ok) b->reply = (int)(whole(v) & 255); else behaviour_fail(b, "a bus rule must return a number from 0 to 255");
        }
        lua_pop(b->L, 1);
    }
}

double behaviour_next(behaviour_t *b)
{
    double t = INFINITY;
    if (b->error[0]) return t;
    for (int i = 0; i < b->everys; i++) t = fmin(t, b->every[i].next);
    for (int i = 0; i < b->afters; i++) t = fmin(t, b->after[i].when);
    return t;
}

/* Runs the earliest timer that is due. Only one, so that the circuit sees each step. */
void behaviour_timers(behaviour_t *b)
{
    double now = b->now, t = behaviour_next(b);
    if (t > now) return;
    b->now = t;
    int k = 0;
    while (k < b->afters && b->after[k].when != t) k++;
    if (k < b->afters) {
        int fn = b->after[k].fn;
        memmove(&b->after[k], &b->after[k + 1], sizeof(after_t) * (size_t)(--b->afters - k));
        if (run(b, fn, 0, 0, 0)) lua_pop(b->L, 1);
        luaL_unref(b->L, LUA_REGISTRYINDEX, fn);
    } else {
        every_t *e = b->every;
        while (e->next != t) e++;
        e->next = t + interval(b, e);
        if (run(b, e->fn, 0, 0, 0)) lua_pop(b->L, 1);
    }
    b->now = now;
}

bool behaviour_input(behaviour_t *b, const char *name, double value)
{
    for (int i = 0; i < b->inputs; i++) {
        if (strcmp(b->input[i], name)) continue;
        lua_pushstring(b->L, name);
        lua_pushnumber(b->L, value);
        lua_rawset(b->L, 2);
        return true;
    }
    return false;
}

void behaviour_bus_byte(behaviour_t *b, int byte, int index) { if (byte >= 0) b->byte = byte; b->index = index; }
int behaviour_reply(behaviour_t *b) { return b->reply; }

const struct bus_pins *behaviour_i2c(behaviour_t *b, int *address)
{
    if (!b->i2c.used) return NULL;
    if (address) *address = (b->address_fn == LUA_NOREF ? b->address : (int)whole(run_number(b, b->address_fn, "the I2C address must be a number"))) & 127;
    return &b->i2c;
}
const struct bus_pins *behaviour_spi(behaviour_t *b, int *mode) { *mode = b->spi_mode; return b->spi.used ? &b->spi : NULL; }
const struct bus_pins *behaviour_uart(behaviour_t *b, double *baud) { *baud = b->baud; return b->uart.used ? &b->uart : NULL; }
int behaviour_uart_next(behaviour_t *b) { return b->tx_rd == b->tx_wr ? -1 : b->tx[b->tx_rd++ % sizeof b->tx]; }

part_look_t behaviour_look(behaviour_t *b)
{
    return (part_look_t){ fmod(angle_now(b), 360), b->rpm, b->light, b->color, b->text, b->error, b->width, b->height, b->pixels, b->version };
}
