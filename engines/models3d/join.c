/*
 * join.c - puts the STEP files of parts into the STEP file of a board.
 *
 *   part_model join out.step board.step parts.txt
 *
 * parts.txt:  root product_definition shape_representation         the numbers of the board's records that the parts go into
 *             name <tab> file <tab> x y z  zx zy zz  xx xy xz      where the part is, and where its Z and X axes point
 * A file that several parts use is copied once.
 */
#include "step.h"
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MAX_ROOTS 64
typedef struct { char *file; int count, product[MAX_ROOTS], shape[MAX_ROOTS]; } copied;

static char *load(const char *path, size_t *size)
{
	FILE *f = fopen(path, "rb");
	if (!f) return NULL;
	fseek(f, 0, SEEK_END);
	long n = ftell(f);
	rewind(f);
	char *text = malloc((size_t)n + 1);
	*size = fread(text, 1, (size_t)n, f);
	text[*size] = 0;
	fclose(f);
	return text;
}

/* The records between DATA; and ENDSEC;, and the highest number in them. */
static const char *section(const char *text, const char **to, int *highest)
{
	const char *s = strstr(text, "DATA;"), *t;
	if (!s) return NULL;
	int quoted = 0;
	*highest = 0;
	for (t = s += 5; *t; t++) {
		if (*t == '\'') quoted = !quoted;
		if (quoted) continue;
		if (*t == '#' && isdigit((unsigned char)t[1])) { int n = atoi(t + 1); if (n > *highest) *highest = n; }
		if (*t == 'E' && !strncmp(t, "ENDSEC;", 7)) break;
	}
	*to = t;
	return s;
}

static void copy(FILE *out, const char *s, const char *to, int by)
{
	int quoted = 0;
	while (s < to) {
		if (*s == '\'') quoted = !quoted;
		if (*s == '#' && !quoted && isdigit((unsigned char)s[1])) {
			fprintf(out, "#%d", atoi(s + 1) + by);
			for (s++; isdigit((unsigned char)*s); s++) { }
		} else fputc(*s++, out);
	}
	fputc('\n', out);
}

/* The products that are not inside another one, with their shapes. */
static void roots(copied *c, int highest, int by)
{
	char *inside = calloc((size_t)highest + 1, 1);
	for (int id = 1; id <= highest; id++) { int p = step_part(id, "NEXT_ASSEMBLY_USAGE_OCCURRENCE"); if (p >= 0 && step_ref(p, 4) <= highest) inside[step_ref(p, 4)] = 1; }
	for (int id = 1; id <= highest && c->count < MAX_ROOTS; id++) {
		int p = step_part(id, "SHAPE_DEFINITION_REPRESENTATION"), of = step_part(step_ref(p, 0), "PRODUCT_DEFINITION_SHAPE"), product = step_ref(of, 2);
		if (p < 0 || !product || inside[product] || strncmp(step_type(product), "PRODUCT_DEFINITION", 18)) continue;
		c->product[c->count] = product + by;
		c->shape[c->count++] = step_ref(p, 1) + by;
	}
	free(inside);
}

int join_step(const char *out_path, const char *base_path, const char *list_path)
{
	size_t size;
	int next, root_product = 0, root_shape = 0, done_count = 0, done_room = 0, part = 0;
	const char *to;
	char *base = load(base_path, &size), *list = load(list_path, &size);
	const char *from = base ? section(base, &to, &next) : NULL;
	FILE *out = from && list ? fopen(out_path, "wb") : NULL;
	if (!out) { fprintf(stderr, "cannot join %s\n", out_path); return 0; }
	fwrite(base, 1, (size_t)(from - base), out);
	copy(out, from, to, 0);
	next++;
	copied *done = NULL;
	for (char *line = strtok(list, "\r\n"); line; line = strtok(NULL, "\r\n")) {
		if (sscanf(line, "root %d %d", &root_product, &root_shape) == 2) continue;
		char *file = strchr(line, '\t'), *at = file ? strchr(file + 1, '\t') : NULL;
		double n[9];
		if (!at) continue;
		*file++ = 0;
		*at++ = 0;
		if (sscanf(at, "%lf %lf %lf %lf %lf %lf %lf %lf %lf", n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7, n + 8) != 9) continue;
		int k = 0;
		while (k < done_count && strcmp(done[k].file, file)) k++;
		if (k == done_count) {
			done = grow(done, &done_room, done_count + 1, sizeof *done);
			memset(&done[done_count++], 0, sizeof *done);
			done[k].file = file;
			char *text = load(file, &size);
			int highest;
			const char *end, *s = text ? section(text, &end, &highest) : NULL;
			if (s && step_open(text, size)) {
				roots(&done[k], highest, next);
				copy(out, s, end, next);
				next += highest + 1;
			}
			if (!done[k].count) fprintf(stderr, "no part in %s\n", file);
			free(text);
		}
		for (int r = 0; r < done[k].count; r++) {
			part++;
			fprintf(out, "#%d=CARTESIAN_POINT('',(0.,0.,0.));\n#%d=DIRECTION('',(0.,0.,1.));\n#%d=DIRECTION('',(1.,0.,0.));\n#%d=AXIS2_PLACEMENT_3D('',#%d,#%d,#%d);\n", next, next + 1, next + 2, next + 3, next, next + 1, next + 2);
			fprintf(out, "#%d=CARTESIAN_POINT('',(%.6f,%.6f,%.6f));\n#%d=DIRECTION('',(%.9f,%.9f,%.9f));\n#%d=DIRECTION('',(%.9f,%.9f,%.9f));\n#%d=AXIS2_PLACEMENT_3D('',#%d,#%d,#%d);\n",
				next + 4, n[0], n[1], n[2], next + 5, n[3], n[4], n[5], next + 6, n[6], n[7], n[8], next + 7, next + 4, next + 5, next + 6);
			fprintf(out, "#%d=NEXT_ASSEMBLY_USAGE_OCCURRENCE('m%d','%s','',#%d,#%d,$);\n#%d=PRODUCT_DEFINITION_SHAPE('','',#%d);\n", next + 8, part, line, root_product, done[k].product[r], next + 9, next + 8);
			fprintf(out, "#%d=ITEM_DEFINED_TRANSFORMATION('','',#%d,#%d);\n", next + 10, next + 3, next + 7);
			fprintf(out, "#%d=(REPRESENTATION_RELATIONSHIP('','',#%d,#%d)REPRESENTATION_RELATIONSHIP_WITH_TRANSFORMATION(#%d)SHAPE_REPRESENTATION_RELATIONSHIP());\n", next + 11, done[k].shape[r], root_shape, next + 10);
			fprintf(out, "#%d=CONTEXT_DEPENDENT_SHAPE_REPRESENTATION(#%d,#%d);\n", next + 12, next + 11, next + 9);
			next += 13;
		}
	}
	fputs(to, out);
	free(base);
	free(list);
	return !fclose(out);
}
