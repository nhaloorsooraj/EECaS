/* emu_bridge.c - stdin/stdout IPC bridge around rp2040emu for Godot 4.
 * Build: build.bat, or CMakeLists.txt at the root on any system
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdbool.h>
#include "rp2040emu_api.h"

#ifdef _WIN32
#include <io.h>
#include <fcntl.h>
#include <windows.h>
static double seconds(void) { LARGE_INTEGER t, f; QueryPerformanceCounter(&t); QueryPerformanceFrequency(&f); return (double)t.QuadPart / (double)f.QuadPart; }
#else
#include <time.h>
static double seconds(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (double)t.tv_sec + (double)t.tv_nsec * 1e-9; }
#endif

#define LONGEST 0.15      /* s: a run ends after this, also if less time was simulated than asked for, so that the window never waits long */
#define FIRST_US 0.05     /* of a run */

static void print_hex(const unsigned char *buf, int len) {
    static const char hex[] = "0123456789abcdef";
    for (int i = 0; i < len; i++) {
        putchar(hex[(buf[i] >> 4) & 0xf]);
        putchar(hex[buf[i] & 0xf]);
    }
}

static int hex_val(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

static void url_decode(char *s) {
    char *out = s;
    for (; *s; s++) {
        if (*s == '%' && s[1] && s[2]) { *out++ = (char)(hex_val(s[1]) << 4 | hex_val(s[2])); s += 2; }
        else *out++ = *s;
    }
    *out = 0;
}

/* One bridge runs one board, or several that are wired to each other. "CHIP n" says which one the next commands are for. */
static emu_t *chips[LINK_CHIPS];
static emu_link_t *link_;

static void unlink_all(void) { if (link_) emu_unlink(link_); link_ = NULL; }

static bool any_held(void) { for (int i = 0; i < LINK_CHIPS; i++) if (chips[i] && emu_held(chips[i])) return true; return false; }

static void print_state(emu_t *emu) {
    static char con_buf[4096];
    char reason[256];
    int stopped = emu_stopped(emu, reason, sizeof(reason));
    int n = emu_console_read(emu, con_buf, sizeof(con_buf));
    printf("STATE %.3f", emu_time_us(emu));
    for (int what = 0; what < 4; what++)                     /* outputs, which are on, pull-ups, pull-downs: 32 pins each, "," between */
        for (int from = 0; from < emu_pins(emu); from += 32)
            printf("%c%x", from ? ',' : ' ', !what ? emu_gpio_out(emu, from) : what == 1 ? emu_gpio_oe(emu, from) : emu_gpio_pulls(emu, what == 2, from));
    printf(" %d ", stopped ? 1 : emu_held(emu) ? 2 : 0);
    print_hex((const unsigned char *)con_buf, n < 0 ? 0 : n);
    if (stopped) printf(" %s", reason);
    printf("\n");
}

int main(void) {
#ifdef _WIN32
    _setmode(_fileno(stdout), _O_BINARY);
#endif
    setvbuf(stdout, NULL, _IONBF, 0);

    int chip = 0;
#define emu chips[chip]
    static char line[1 << 20];

    while (fgets(line, sizeof(line), stdin)) {
        size_t len = strlen(line);
        while (len > 0 && (line[len - 1] == '\n' || line[len - 1] == '\r')) {
            line[--len] = '\0';
        }
        if (len == 0) continue;

        if (strncmp(line, "OPEN ", 5) == 0) {
            unlink_all();
            if (emu) { emu_close(emu); emu = NULL; }
            char *path = strchr(line + 5, ' ');                      /* OPEN <chip, or -> <path> */
            if (path) *path++ = 0;
            emu = emu_open(path && path[0] ? path : NULL, line + 5);
            if (!emu) {
                printf("ERR %s\n", emu_error());
            } else {
                printf("OK\n");
            }
        } else if (strcmp(line, "CLOSE") == 0) {
            unlink_all();
            if (emu) { emu_close(emu); emu = NULL; }
            printf("OK\n");
        } else if (strcmp(line, "RESET") == 0) {
            if (emu) emu_reset(emu);
            printf("OK\n");
        } else if (strncmp(line, "RUN ", 4) == 0) {
            double us = atof(line + 4);
            if (!emu) {
                printf("NOEMU\n");
                continue;
            }
            /* Short pieces first: how long one takes is only known afterwards. */
            double start = seconds(), piece = FIRST_US, begun = emu_time_us(emu), done = 0;
            while (us - done > 1e-6 && (done == 0 || seconds() - start < LONGEST)) {
                double now = piece < us - done ? piece : us - done;
                if (link_) emu_link_run(link_, now); else emu_run_us(emu, now);
                done = link_ ? done + now : emu_time_us(emu) - begun;
                if ((now > 0 && done == 0) || any_held()) break;      /* it has stopped */
                piece *= 4;
            }
            if (!link_) print_state(emu);
            else for (int i = 0; i < LINK_CHIPS; i++) if (chips[i]) print_state(chips[i]);
        } else if (strncmp(line, "CHIP ", 5) == 0) {
            int n = atoi(line + 5);
            if (n >= 0 && n < LINK_CHIPS) chip = n;
        } else if (strncmp(line, "LINK ", 5) == 0) {      /* how many chips, and what is joined, see emu_link(). "LINK 0": alone again */
            int count = 0, used = 0;
            unlink_all();
            sscanf(line + 5, "%d %n", &count, &used);
            if (count > 1 && count <= LINK_CHIPS) link_ = emu_link(chips, count, line + 5 + used);
            printf("OK\n");
        } else if (strncmp(line, "DRIVE ", 6) == 0) {
            int pin = 0, lvl = -1;
            if (emu && sscanf(line + 6, "%d %d", &pin, &lvl) == 2) {
                emu_gpio_drive(emu, pin, lvl);
            }
            printf("OK\n");
        } else if (strncmp(line, "ADC ", 4) == 0) {
            int ch = 0;
            double v = -1;
            if (emu && sscanf(line + 4, "%d %lf", &ch, &v) == 2) emu_adc_volts(emu, ch, v);
            printf("OK\n");
        } else if (strncmp(line, "DEVICES ", 8) == 0) {
            for (char *c = line; *c; c++) if (*c == ';') *c = '\n';
            printf("OK %d\n", emu ? emu_set_devices(emu, line + 8) : 0);
        } else if (strncmp(line, "NETS ", 5) == 0) {
            if (emu) emu_set_nets(emu, line + 5);
            printf("OK\n");
        } else if (strncmp(line, "INPUT ", 6) == 0) {
            int device = 0;
            char name[64];
            double v = 0;
            if (emu && sscanf(line + 6, "%d %63s %lf", &device, name, &v) == 3) emu_device_input(emu, device, name, v);
            printf("OK\n");
        } else if (strncmp(line, "HEAR ", 5) == 0) {       /* part, bytes in hex */
            char *hex = strchr(line + 5, ' '), bytes[512];
            int n = 0;
            if (hex) *hex++ = 0;
            for (; hex && n < (int)sizeof bytes && hex[0] && hex[1]; hex += 2) bytes[n++] = (char)(hex_val(hex[0]) << 4 | hex_val(hex[1]));
            if (emu && n) emu_part_hear(emu, line + 5, bytes, n);
            printf("OK\n");
        } else if (strncmp(line, "BREAK ", 6) == 0) {     /* all lines with a breakpoint; answers where they are, or NONE */
            int lines[64], places[64], n = 0;
            for (char *p = line + 6, *end; n < 64; p = end) { long v = strtol(p, &end, 10); if (end == p) break; lines[n++] = (int)v; }
            if (!emu || !emu_breakpoints(emu, lines, n, places)) { printf("NONE\n"); continue; }
            printf("OK");
            for (int i = 0; i < n; i++) printf(" %d", places[i]);
            printf("\n");
        } else if (strncmp(line, "STEP ", 5) == 0) {       /* see emu_step() */
            printf(emu && emu_step(emu, atoi(line + 5)) ? "OK\n" : "NONE\n");
        } else if (strncmp(line, "WHERE ", 6) == 0) {      /* the function of the call stack whose variables are wanted, 0 the innermost */
            static char json[1 << 18];
            if (!emu || emu_debug_state(emu, atoi(line + 6), json, sizeof json) <= 0) strcpy(json, "{}");
            printf("%s\n", json);
        } else if (strcmp(line, "MODELS") == 0) {        /* of the IC engine */
            static char json[1 << 17];
            printf("%s\n", emu_models(json, sizeof json) > 0 ? json : "[]");
        } else if (strcmp(line, "PARTS") == 0) {
            static char json[1 << 18];
            if (!emu || emu_device_states(emu, json, sizeof json) <= 0) strcpy(json, "{}");
            printf("%s\n", json);
        } else if (strncmp(line, "CHECK ", 6) == 0) {     /* pin names, a space, the code; both %-encoded */
            char *code = strchr(line + 6, ' ');
            if (!code) { printf("ERR\n"); continue; }
            *code++ = 0;
            url_decode(line + 6); url_decode(code);
            printf("OK %s\n", emu_check_behaviour(line + 6, code));
        } else if (strncmp(line, "FRAME ", 6) == 0) {
            static unsigned char pixels[640 * 480 * 3];
            int device = 0, w, h, flags, n = 0;
            unsigned version = 0;
            sscanf(line + 6, "%d %u", &device, &version);
            if (emu) n = emu_device_frame(emu, device, &version, &w, &h, &flags, pixels, sizeof pixels);
            if (!n) { printf("SAME\n"); continue; }
            printf("FRAME %u %d %d %d\n", version, w, h, flags);
            fwrite(pixels, 1, (size_t)n, stdout);
        } else if (strncmp(line, "SCOPE ", 6) == 0) {      /* interval, count, trigger channel, level, edge, wait, channels */
            double interval, level, wait;
            int count, trigger, edge, used = 0;
            sscanf(line + 6, "%lf %d %d %lf %d %lf %n", &interval, &count, &trigger, &level, &edge, &wait, &used);
            printf("OK %d\n", emu && used ? emu_scope(emu, interval, count, trigger, level, edge, wait, line + 6 + used) : 0);
        } else if (strcmp(line, "TRACE") == 0) {
            static float samples[4 * 4096];
            int channels = 0, hit = -1, n = emu ? emu_scope_read(emu, samples, 4 * 4096, &channels, &hit) : 0;
            if (!n) { printf("WAIT\n"); continue; }
            printf("TRACE %d %d %d\n", n, channels, hit);
            fwrite(samples, sizeof *samples, (size_t)(n * channels), stdout);
        } else if (strncmp(line, "LOGIC ", 6) == 0) {      /* length, trigger line, edge, level, nets */
            double length, level;
            int trigger, edge, used = 0;
            sscanf(line + 6, "%lf %d %d %lf %n", &length, &trigger, &edge, &level, &used);
            printf("OK %d\n", emu && used ? emu_logic(emu, length, trigger, edge, level, line + 6 + used) : 0);
        } else if (strncmp(line, "CHANGES ", 8) == 0) {    /* 1: stop, and give what there is. All times, then all levels */
            static double time[1 << 18];
            static uint16_t bits[1 << 18];
            double hit = -1, end = 0;
            int n = emu ? emu_logic_read(emu, atoi(line + 8), time, bits, 1 << 18, &hit, &end) : 0;
            if (!n) { printf("WAIT\n"); continue; }
            printf("CHANGES %d %.6f %.6f\n", n, hit, end);
            fwrite(time, sizeof *time, (size_t)n, stdout);
            fwrite(bits, sizeof *bits, (size_t)n, stdout);
        } else if (strncmp(line, "CONSOLE ", 8) == 0) {
            if (emu) {
                const char *h = line + 8;
                for (size_t i = 0; h[i] && h[i + 1]; i += 2) {
                    int hi = hex_val(h[i]), lo = hex_val(h[i + 1]);
                    if (hi >= 0 && lo >= 0) {
                        emu_console_write(emu, (hi << 4) | lo);
                    }
                }
            }
            printf("OK\n");
        } else if (strcmp(line, "QUIT") == 0) {
            break;
        } else {
            printf("ERR unknown command\n");
        }
    }

    unlink_all();
    for (chip = 0; chip < LINK_CHIPS; chip++) if (emu) emu_close(emu);
    return 0;
}
