/* step.c - the records of a STEP file. */
#include "step.h"
#include <ctype.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

const char *step_text;
value *step_values;
record *step_records;
static int value_count, value_room, record_count, record_room;
static int *by_number, highest, number_room;
static const char *end;
#define MOST_IDS 100000000

/* The names of types, each kept once. */
static char *names[4096];
static const char *name_of(const char *at, int n)
{
	unsigned h = 5381;
	for (int k = 0; k < n; k++) h = h * 33 + (unsigned char)at[k];
	for (unsigned k = h & 4095, tries = 0; tries < 4096; k = (k + 1) & 4095, tries++) {
		if (!names[k]) {
			names[k] = malloc((size_t)n + 1);
			memcpy(names[k], at, (size_t)n);
			names[k][n] = 0;
		}
		if ((int)strlen(names[k]) == n && !memcmp(names[k], at, (size_t)n)) return names[k];
	}
	return "";
}

static const char *space(const char *s)
{
	for (;;) {
		while (s < end && isspace((unsigned char)*s)) s++;
		if (s + 1 >= end || s[0] != '/' || s[1] != '*') return s;
		for (s += 2; s + 1 < end && (s[0] != '*' || s[1] != '/'); s++) { }
		s += 2;
	}
}
static int is_name(char c) { return isalnum((unsigned char)c) || c == '_'; }

/* The number behind a #. One that is too large stays too large, and does not come round. */
static int read_id(const char **s)
{
	int id = 0;
	for ((*s)++; *s < end && isdigit((unsigned char)**s); (*s)++) if (id <= MOST_IDS) id = id * 10 + **s - '0';
	return id;
}

static const char *read_list(const char *s, int *first, int *count);

static const char *read_value(const char *s, value *v)
{
	s = space(s);
	v->kind = '$'; v->a = v->n = 0; v->d = 0;
	if (s >= end) return s;
	if (*s == '#') { v->kind = '#'; v->a = read_id(&s); }
	else if (*s == '(') { v->kind = '('; s = read_list(s + 1, &v->a, &v->n); }
	else if (*s == '\'') {
		v->kind = '\'';
		v->a = (int)(++s - step_text);
		while (s < end && (*s != '\'' || (s + 1 < end && s[1] == '\''))) s += *s == '\'' ? 2 : 1;
		v->n = (int)(s - step_text) - v->a;
		s++;
	} else if (*s == '.' && s + 1 < end && !isdigit((unsigned char)s[1])) {
		v->kind = '.';
		v->a = (int)(++s - step_text);
		while (s < end && *s != '.') s++;
		v->n = (int)(s - step_text) - v->a;
		s++;
	} else if (isdigit((unsigned char)*s) || strchr("+-.", *s)) { char *to; v->kind = '0'; v->d = strtod(s, &to); s = to > s ? to : s + 1; }
	else if (is_name(*s)) {       /* LENGTH_MEASURE(2.) counts as 2. */
		while (s < end && is_name(*s)) s++;
		s = space(s);
		if (s < end && *s == '(') { value in; int a, n; s = read_list(s + 1, &a, &n); in = n ? step_values[a] : *v; *v = in; }
	} else s++;
	return s;
}

static const char *read_list(const char *s, int *first, int *count)
{
	value small[16], *list = small;
	int n = 0, room = 16;
	for (;;) {
		s = space(s);
		if (s >= end) break;
		if (*s == ')') { s++; break; }
		if (*s == ',') { s++; continue; }
		if (n == room) {
			value *more = malloc((size_t)room * 2 * sizeof *more);
			memcpy(more, list, (size_t)n * sizeof *more);
			if (list != small) free(list);
			list = more;
			room *= 2;
		}
		s = read_value(s, &list[n++]);
	}
	step_values = grow(step_values, &value_room, value_count + n, sizeof *step_values);
	memcpy(step_values + value_count, list, (size_t)n * sizeof *list);
	*first = value_count;
	*count = n;
	value_count += n;
	if (list != small) free(list);
	return s;
}

static const char *read_part(const char *s, int *made)
{
	const char *from = s = space(s);
	while (s < end && is_name(*s)) s++;
	const char *type = name_of(from, (int)(s - from));
	s = space(s);
	step_records = grow(step_records, &record_room, record_count + 1, sizeof *step_records);
	int k = record_count++, a = 0, n = 0;
	if (s < end && *s == '(') s = read_list(s + 1, &a, &n);
	step_records[k].type = type;
	step_records[k].a = a;
	step_records[k].n = n;
	step_records[k].more = -1;
	*made = k;
	return s;
}

/* May be called again for another file: the records of the last one are forgotten. */
int step_open(const char *text, size_t size)
{
	value_count = record_count = highest = 0;
	for (int k = 0; k < number_room; k++) by_number[k] = -1;
	step_text = text;
	end = text + size;
	const char *s = strstr(text, "DATA;");
	if (!s) return 0;
	for (s += 5; s < end;) {
		s = space(s);
		if (s >= end || *s != '#') break;
		int id = read_id(&s);
		if (id > MOST_IDS) return 0;
		s = space(s);
		if (s < end && *s == '=') s = space(s + 1);
		int from = number_room;
		by_number = grow(by_number, &number_room, id + 1, sizeof(int));
		for (int k = from; k < number_room; k++) by_number[k] = -1;
		if (id > highest) highest = id;
		if (s < end && *s == '(') {
			int last = -1;
			for (s = space(s + 1); s < end && *s != ')'; s = space(s)) {
				int k;
				if (!is_name(*s)) { s++; continue; }
				s = read_part(s, &k);
				if (last < 0) by_number[id] = k; else step_records[last].more = k;
				last = k;
			}
		} else s = read_part(s, &by_number[id]);
		while (s < end && *s != ';') s++;
		s++;
	}
	return highest;
}

int step_first(int id) { return id > 0 && id <= highest ? by_number[id] : -1; }
int step_part(int id, const char *type)
{
	for (int k = step_first(id); k >= 0; k = step_records[k].more) if (!strcmp(step_records[k].type, type)) return k;
	return -1;
}
const char *step_type(int id) { return step_first(id) >= 0 ? step_records[step_first(id)].type : ""; }
value step_get(int part, int k)
{
	value none = { '$', 0, 0, 0 };
	return part >= 0 && k >= 0 && k < step_records[part].n ? step_values[step_records[part].a + k] : none;
}
value step_at(value list, int k)
{
	value none = { '$', 0, 0, 0 };
	return list.kind == '(' && k >= 0 && k < list.n ? step_values[list.a + k] : none;
}
/* Damaged files point to records that are not there. */
static int known(value v) { return v.kind == '#' && v.a > 0 && v.a <= highest ? v.a : 0; }
int step_ref(int part, int k) { return known(step_get(part, k)); }
int step_ref_at(value list, int k) { return known(step_at(list, k)); }
double step_number(int part, int k) { return step_get(part, k).d; }
int step_is(value v, const char *word) { return v.kind == '.' && v.n == (int)strlen(word) && !strncmp(step_text + v.a, word, (size_t)v.n); }

static vec3 triple(int id)
{
	value list = step_get(step_first(id), 1);
	return v3(step_at(list, 0).d, step_at(list, 1).d, step_at(list, 2).d);
}
mat step_axes(int id)
{
	int p = step_first(id);
	vec3 o = triple(step_ref(p, 1)), z = v3(0, 0, 1), x = v3(1, 0, 0);
	if (step_ref(p, 2)) z = unit(triple(step_ref(p, 2)));
	if (step_ref(p, 3)) x = triple(step_ref(p, 3));
	x = sub(x, mul(z, dot(x, z)));
	if (length(x) < 1e-9) x = cross(fabs(z.x) < 0.9 ? v3(1, 0, 0) : v3(0, 1, 0), z);
	x = unit(x);
	vec3 y = cross(z, x);
	mat m = { { x.x, y.x, z.x, o.x, x.y, y.y, z.y, o.y, x.z, y.z, z.z, o.z } };
	return m;
}

double step_unit(void)
{
	static const struct { const char *name; double size; } sizes[] = { { "MILLI", 1 }, { "CENTI", 10 }, { "DECI", 100 }, { "MICRO", 0.001 }, { "KILO", 1e6 } };
	double plain = 0;
	for (int id = 1; id <= highest; id++) {
		if (step_part(id, "LENGTH_UNIT") < 0) continue;
		int by = step_part(id, "CONVERSION_BASED_UNIT");
		if (by >= 0) {
			/* An inch says how many of the plain unit it is. */
			int measure = step_first(step_ref(by, 1)), si = step_part(step_ref(measure, 1), "SI_UNIT");
			double one = 1000;
			for (int k = 0; k < 5; k++) if (step_is(step_get(si, 0), sizes[k].name)) one = sizes[k].size;
			if (measure >= 0) return step_number(measure, 0) * one;
		}
		int si = step_part(id, "SI_UNIT");
		if (si < 0 || plain > 0) continue;
		plain = 1000;
		for (int k = 0; k < 5; k++) if (step_is(step_get(si, 0), sizes[k].name)) plain = sizes[k].size;
	}
	return plain > 0 ? plain : 1;
}
