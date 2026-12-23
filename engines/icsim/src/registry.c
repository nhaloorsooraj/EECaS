/* registry.c - the list of models, what their texts mean, and circuits from text. */
#include "engine.h"
#include <ctype.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* One list for each file of models/, ending with NULL. */
extern const ic_model_t *const passive_models[], *const logic_models[], *const analog_models[], *const driver_models[], *const bus_models[], *const instrument_models[], *const can_models[], *const wireless_models[];
static const ic_model_t *const *const FILES[] = { passive_models, logic_models, analog_models, driver_models, bus_models, instrument_models, can_models, wireless_models };

int icsim_models(const ic_model_t *const **list)
{
    static const ic_model_t *all[256];
    static int n;
    if (!n) for (size_t f = 0; f < sizeof FILES / sizeof *FILES; f++) for (int i = 0; FILES[f][i] && n < 256; i++) all[n++] = FILES[f][i];
    *list = all;
    return n;
}

const ic_model_t *icsim_find(const char *name)
{
    const ic_model_t *const *list;
    int n = icsim_models(&list);
    for (int i = 0; i < n; i++) if (!strcmp(list[i]->name, name)) return list[i];
    return NULL;
}

double icsim_number(const char *text)
{
    static const struct { char c; double by; } SCALE[] = { { 'p', 1e-12 }, { 'n', 1e-9 }, { 'u', 1e-6 }, { 'P', 1e-12 }, { 'N', 1e-9 }, { 'U', 1e-6 }, { 'm', 1e-3 }, { 'k', 1e3 }, { 'K', 1e3 }, { 'M', 1e6 }, { 'G', 1e9 } };
    char *end;
    double v = strtod(text, &end);
    for (size_t i = 0; i < sizeof SCALE / sizeof *SCALE; i++) {
        if (*end != SCALE[i].c) continue;
        if (isdigit((unsigned char)end[1])) { char *last; double part = strtod(end + 1, &last); v += part / pow(10, (double)(last - end - 1)); }      /* 4k7 */
        return v * SCALE[i].by;
    }
    return v;
}

int read_pins(const ic_model_t *m, pin_info_t *out)
{
    static const char MARKS[] = ">*=+-.";
    static const int KINDS[] = { IC_OUT, IC_IO, IC_PASSIVE, IC_SUPPLY, IC_GROUND, IC_UNUSED };
    int n = 0;
    for (const char *p = m->pins; *p; ) {
        while (*p == ' ') p++;
        size_t len = strcspn(p, " ");
        if (!len) break;
        const char *mark = len > 1 ? strchr(MARKS, p[len - 1]) : NULL;
        pin_info_t *info = &out[n++];
        size_t letters = len - (mark != NULL);
        memcpy(info->name, p, letters);
        info->name[letters] = 0;
        info->kind = mark ? KINDS[mark - MARKS] : IC_IN;
        p += len;
    }
    return n;
}

int read_params(const ic_model_t *m, param_info_t *out)
{
    int n = 0, used;
    for (const char *p = m->params; p && sscanf(p, " %23[^=]=%135[^: ]%n", out[n].name, out[n].text, &used) == 2; n++) {
        p += used;
        out[n].unit[0] = 0;
        if (*p == ':') { sscanf(p + 1, "%47s", out[n].unit); p += 1 + strlen(out[n].unit); }
        out[n].value = icsim_number(out[n].text);
    }
    return n;
}

int icsim_describe(char *json, int max)
{
    static const char *const KINDS[] = { "input", "output", "both", "passive", "supply", "ground", "unused" };
    const ic_model_t *const *list;
    int count = icsim_models(&list), n = snprintf(json, (size_t)max, "[");
    for (int i = 0; i < count && n < max; i++) {
        pin_info_t pin[MAX_IC_PINS];
        param_info_t param[PARAMS];
        int pins = read_pins(list[i], pin), params = read_params(list[i], param);
        n += snprintf(json + n, (size_t)(max - n), "%s{\"name\":\"%s\",\"title\":\"%s\",\"group\":\"%s\",\"pins\":[", i ? "," : "", list[i]->name, list[i]->title, list[i]->group);
        for (int k = 0; k < pins && n < max; k++) n += snprintf(json + n, (size_t)(max - n), "%s[\"%s\",\"%s\"]", k ? "," : "", pin[k].name, KINDS[pin[k].kind]);
        if (n < max) n += snprintf(json + n, (size_t)(max - n), "],\"params\":[");
        for (int k = 0; k < params && n < max; k++) n += snprintf(json + n, (size_t)(max - n), "%s[\"%s\",\"%s\",\"%s\"]", k ? "," : "", param[k].name, param[k].text, param[k].unit);
        if (n < max) n += snprintf(json + n, (size_t)(max - n), "]}");
    }
    if (n < max) n += snprintf(json + n, (size_t)(max - n), "]");
    return n < max ? n : 0;
}

/* ---------------- circuits from text ---------------------------------------- */
int icsim_net(icsim_t *s, const char *name)
{
    for (int i = 0; i < s->nets; i++) if (!strcmp(s->net[i].name, name)) return s->net[i].node;
    return -1;
}

ic_t *icsim_part(icsim_t *s, const char *name)
{
    for (int i = 0; i < s->ics; i++) if (!strcmp(s->ic[i]->name, name)) return s->ic[i];
    return NULL;
}

static int net(icsim_t *s, const char *name)
{
    int node = !strcmp(name, "-") ? icsim_node(s) : icsim_net(s, name);
    if (node >= 0) return node;
    s->net = grow(s->net, s->nets, &s->net_room, sizeof(name_t));
    snprintf(s->net[s->nets].name, sizeof s->net->name, "%s", name);
    return s->net[s->nets++].node = icsim_node(s);
}

int icsim_nets(icsim_t *s) { return s->nets; }
const char *icsim_net_name(icsim_t *s, int i) { return s->net[i].name; }
int icsim_parts(icsim_t *s) { return s->ics; }
ic_t *icsim_part_at(icsim_t *s, int i) { return s->ic[i]; }
const char *icsim_name(ic_t *ic) { return ic->name; }
int icsim_level(ic_t *port) { return port->watch[0].above; }
const ic_i2c_t *icsim_i2c(ic_t *ic) { return ic->model->i2c; }
int icsim_pin_node(ic_t *ic, const char *pin) { int k = ic_pin(ic, pin); return k < 0 ? -1 : ic->pin[k].node; }

icsim_t *icsim_read(const char *text, char *problem, int max)
{
    icsim_t *s = icsim_new();
    problem[0] = 0;
    while (*text) {
        char line[2300], name[48], model[32], params[512], nets[1600];
        double volts;
        size_t len = strcspn(text, "\n");
        snprintf(line, sizeof line, "%.*s", (int)len, text);
        text += len + (text[len] == '\n');
        if (!line[0]) continue;
        if (sscanf(line, "fix %31s %lf", name, &volts) == 2) { icsim_fix(s, net(s, name), volts); continue; }
        if (sscanf(line, "part %47s %31s %511s %1599s", name, model, params, nets) != 4) { snprintf(problem, (size_t)max, "cannot read: %.80s", line); continue; }
        const ic_model_t *m = icsim_find(model);
        if (!m) { snprintf(problem, (size_t)max, "%s: there is no model %s", name, model); continue; }
        int nodes[MAX_IC_PINS], n = 0;
        pin_info_t info[MAX_IC_PINS];
        for (char *t = strtok(nets, ","); t && n < MAX_IC_PINS; t = strtok(NULL, ",")) nodes[n++] = net(s, t);
        if (n != read_pins(m, info)) { snprintf(problem, (size_t)max, "%s: %s has %d pins, not %d", name, model, read_pins(m, info), n); continue; }
        for (char *c = params; *c; c++) if (*c == ';') *c = ' ';
        icsim_add(s, model, name, params[0] == '-' ? NULL : params, nodes);
    }
    return s;
}
