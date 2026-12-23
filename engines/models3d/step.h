/* The records of a STEP file (ISO 10303-21): #12=NAME(values) or #12=(NAME(values)NAME(values)). */
#ifndef STEP_H
#define STEP_H
#include "mesh.h"

typedef struct { char kind; int a, n; double d; } value;       /* '#' a: the record; '0' d; '\'' and '.' a: place in the text, n letters; '(' a: first of n values; '$' nothing */
typedef struct { const char *type; int a, n, more; } record;    /* more: the next part of a record with several, -1 for none */

extern const char *step_text;
extern value *step_values;
int step_open(const char *text, size_t size);        /* gives the highest number */
int step_part(int id, const char *type);             /* the part of record #id with this type, -1 without one */
const char *step_type(int id);                       /* "" if there is no such record. The first part's type */
int step_first(int id);                              /* its first part, -1 */
extern record *step_records;
value step_get(int part, int k);                     /* value k of a part */
value step_at(value list, int k);
int step_ref(int part, int k);                       /* the number of the record it points to, 0 */
int step_ref_at(value list, int k);
double step_number(int part, int k);
int step_is(value v, const char *word);              /* .WORD. */
mat step_axes(int id);                               /* AXIS2_PLACEMENT_3D */
double step_unit(void);                              /* mm in one unit of length */
#endif
