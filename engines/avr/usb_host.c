#include "usb_host.h"
#include "../../thirdparty/simavr/sim/avr_usb.h"
#include <stdbool.h>
#include <string.h>

/* === CONTROL KNOBS === */
#define FRAME_US 1000                     /* how often the endpoints are looked at */
#define SOON_US  50                       /* between the packets of a request */
#define START_US 20000                    /* after the chip shows itself, and after the reset */

enum { AWAY, NEW, ADDRESS, DESCRIBE, CONFIGURE, SPEED, READY, RUNNING, DEAF };
enum { SETUP, DATA, STATUS };

static int transfer(avr_t *core, uint32_t what, uint8_t endpoint, uint8_t *data, uint32_t *size)
{
    struct avr_io_usb packet = { .pipe = endpoint, .sz = *size, .buf = data };
    int answer = avr_ioctl(core, what, &packet);
    *size = packet.sz;
    return answer;
}

/* One step of a request. 1: done, 0: go on later, -1: the chip refuses. */
static int request(usb_host_t *h, avr_t *core, const uint8_t setup[8], uint8_t *data)
{
    uint8_t packet[64];
    uint32_t length = setup[6] | (uint32_t)setup[7] << 8, n;
    bool in = setup[0] & 0x80;
    int answer;
    switch (h->stage) {
    case SETUP:
        n = 8; h->got = 0;
        memcpy(packet, setup, 8);
        if (transfer(core, AVR_IOCTL_USB_SETUP, 0, packet, &n) == AVR_IOCTL_USB_OK) h->stage = length ? DATA : STATUS;
        return 0;
    case DATA:
        n = in ? sizeof packet : length;
        answer = transfer(core, in ? AVR_IOCTL_USB_READ : AVR_IOCTL_USB_WRITE, 0, in ? packet : data, &n);
        if (answer == AVR_IOCTL_USB_STALL) return -1;
        if (answer != AVR_IOCTL_USB_OK) return 0;
        if (in) for (uint32_t i = 0; i < n && h->got < length; i++) data[h->got++] = packet[i];
        if (!in || h->got >= length || n < sizeof packet) h->stage = STATUS;
        return 0;
    default:
        n = 0;
        answer = transfer(core, in ? AVR_IOCTL_USB_WRITE : AVR_IOCTL_USB_READ, 0, packet, &n);
        return answer == AVR_IOCTL_USB_STALL ? -1 : answer == AVR_IOCTL_USB_OK;
    }
}

/* Endpoints of the serial port, and which interface takes its settings. */
static void look_through(usb_host_t *h)
{
    bool control = false;
    h->in = h->out = h->wanted = 0;
    for (uint32_t at = 0; at + 2 <= h->got && h->data[at] >= 2 && at + h->data[at] <= h->got; at += h->data[at]) {
        const uint8_t *d = h->data + at;
        if (d[1] == 4 && d[0] >= 9) { control = d[5] == 2; if (control) h->wanted = d[2]; }
        if (d[1] != 5 || d[0] < 7 || (d[3] & 3) != 2) continue;
        uint8_t size = d[4] < sizeof h->held ? d[4] : (uint8_t)sizeof h->held;
        if (d[2] & 0x80) { if (!h->in) { h->in = d[2] & 15; h->in_size = size; } }
        else if (!h->out) { h->out = d[2] & 15; h->out_size = size; }
    }
}

uint32_t usb_host_run(usb_host_t *h, avr_t *core, int (*next)(void *of), void (*print)(void *of, uint8_t byte), void *of)
{
    uint8_t line[7] = { 0x00, 0xc2, 0x01, 0x00, 0, 0, 8 };                       /* 115200 baud, 8N1 */
    const uint8_t address[8] = { 0x00, 5, 1 }, describe[8] = { 0x80, 6, 0, 2, 0, 0, 255 }, configure[8] = { 0x00, 9, 1 };
    const uint8_t speed[8] = { 0x21, 0x20, 0, 0, h->wanted, 0, 7 }, ready[8] = { 0x21, 0x22, 3, 0, h->wanted };
    int done = 0;
    if (h->step == AWAY || h->step == NEW) {
        avr_ioctl(core, AVR_IOCTL_USB_VBUS, (void *)1);
        if (avr_ioctl(core, AVR_IOCTL_USB_RESET, NULL)) { memset(h, 0, sizeof *h); return FRAME_US; }
        h->step++; h->stage = SETUP;
        return START_US;
    }
    switch (h->step) {
    case ADDRESS:   done = request(h, core, address, NULL); break;
    case DESCRIBE:  done = request(h, core, describe, h->data); if (done > 0) look_through(h); break;
    case CONFIGURE: done = request(h, core, configure, NULL); if (done > 0 && !(h->in && h->out)) h->step = DEAF - 1; break;
    case SPEED:     done = request(h, core, speed, line); break;
    case READY:     done = request(h, core, ready, NULL); break;
    case RUNNING: {
        uint8_t packet[64];
        uint32_t n = h->in_size;
        int answer;
        while ((answer = transfer(core, AVR_IOCTL_USB_READ, h->in, packet, &n)) == AVR_IOCTL_USB_OK && n) {
            for (uint32_t i = 0; i < n; i++) print(of, packet[i]);
            n = h->in_size;
        }
        if (answer == AVR_IOCTL_USB_NAK) { memset(h, 0, sizeof *h); return FRAME_US; }        /* unplugged itself */
        for (int c; h->holding < h->out_size && (c = next(of)) >= 0;) h->held[h->holding++] = (uint8_t)c;
        n = (uint32_t)h->holding;
        if (n && transfer(core, AVR_IOCTL_USB_WRITE, h->out, h->held, &n) == AVR_IOCTL_USB_OK) h->holding = 0;
        return FRAME_US;
    }
    default: return FRAME_US;
    }
    if (done) { h->step = done < 0 && h->step != SPEED && h->step != READY ? DEAF : h->step + 1; h->stage = SETUP; }
    return SOON_US;
}
