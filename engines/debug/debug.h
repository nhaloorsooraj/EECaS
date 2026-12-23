/*
 * debug.h - breakpoints and single steps for the program of one chip, in lines of the user's own file.
 *
 * The emulators ask through rp2040_t.watch before each instruction, only while there is something to look for.
 */
#ifndef DEBUG_H
#define DEBUG_H
#include "../rp2040/rp2040.h"

typedef struct debug debug_t;
enum { DEBUG_GO, DEBUG_INTO, DEBUG_OVER, DEBUG_OUT };

debug_t *debug_open(rp2040_t *e, const char *elf);             /* NULL: the file says nothing about its lines */
void     debug_close(debug_t *g);
void     debug_reset(debug_t *g);                              /* the chip starts again, the breakpoints stay */
int      debug_break(debug_t *g, int line);                    /* the line where it is now, 0: there is no code */
void     debug_clear(debug_t *g);
void     debug_go(debug_t *g, int how);                        /* DEBUG_INTO also stops a running program at its next line */
int      debug_state(debug_t *g, int frame, char *json, int max);       /* what is_held shows; frame 0 is the innermost */
#endif
