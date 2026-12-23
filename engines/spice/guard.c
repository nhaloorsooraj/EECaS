/* guard.c - see guard.h. When in doubt it says no: circuits come from others, too. */
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "guard.h"

#define DEEPEST 12         /* files in files */
#define MOST_FILES 2000    /* read for one circuit */
#define LONGEST 4096

static int files;

static int starts(const char *s, const char *word)
{
    while (*word) if (tolower((unsigned char)*s++) != *word++) return 0;
    return 1;
}
static int holds(const char *s, const char *word)
{
    for (; *s; s++) if (starts(s, word)) return 1;
    return 0;
}

static char *read_all(const char *path)
{
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    size_t size = 0, room = 1 << 16;
    char *text = malloc(room + 1);
    while (text) {
        size += fread(text + size, 1, room - size, f);
        if (size < room) break;
        char *more = realloc(text, (room *= 2) + 1);
        if (!more) free(text);
        text = more;
    }
    if (!text) { fprintf(stderr, "Out of memory\n"); exit(2); }
    fclose(f);
    for (size_t i = 0; i < size; i++) if (!text[i]) text[i] = ' ';      /* nothing may hide behind a zero */
    text[size] = 0;
    return text;
}

static int is_whole(const char *path) { return path[0] == '/' || path[0] == '\\' || (isalpha((unsigned char)path[0]) && path[1] == ':'); }

/* The places where ngspice looks for a file, too. */
static char *find(const char *name, const char *from, char *path)
{
    const char *folder = getenv("NGSPICE_INPUT_DIR");
    int n = (int)strlen(from);
    while (n && from[n - 1] != '/' && from[n - 1] != '\\') n--;
    for (int k = 0; k < 3; k++) {
        int got = k == 0 ? snprintf(path, LONGEST, "%.*s%s", is_whole(name) ? 0 : n, from, name) : k == 1 ? snprintf(path, LONGEST, "%s/%s", folder ? folder : ".", name) : snprintf(path, LONGEST, "%s", name);
        char *text = got < LONGEST ? read_all(path) : NULL;
        if (text) return text;
    }
    return NULL;
}

static int look(char *text, const char *path, int depth, char *what, int room)
{
    char name[LONGEST], place[LONGEST];
    if (depth > DEEPEST || ++files > MOST_FILES) { snprintf(what, room, "too many files in files"); return 1; }
    for (char *line = text; line;) {
        char *next = strpbrk(line, "\r\n");
        if (next) *next++ = 0;
        while (isspace((unsigned char)*line)) line++;
        if (starts(line, ".control")) { snprintf(what, room, "a .control block"); return 1; }
        /* ngspice takes these as commands. Rows of signs, as many model files have them, do nothing. */
        if (line[0] == '*' && line[1] == '#') {
            const char *s = line + 2;
            while (isspace((unsigned char)*s)) s++;
            if (*s && (!strchr("#*-=_", *s) || strpbrk(s, ";`!|><&$\\"))) { snprintf(what, room, "the command \"%.60s\"", line); return 1; }
        }
        /* Digital parts that are programs or libraries of their own. */
        if (line[0] != '*' && (holds(line, "d_process") || holds(line, "process_file") || holds(line, "d_cosim"))) { snprintf(what, room, "a part that starts a program"); return 1; }
        int is_lib = starts(line, ".lib");
        if (starts(line, ".inc") || is_lib) {
            char *s = line + 1;
            while (*s && !isspace((unsigned char)*s) && *s != '"' && *s != '\'') s++;
            while (isspace((unsigned char)*s)) s++;
            char quote = *s == '"' || *s == '\'' ? *s++ : 0;
            int n = 0;
            while (*s && n < LONGEST - 1 && (quote ? *s != quote : !isspace((unsigned char)*s))) name[n++] = *s++;
            name[n] = 0;
            if (*s) s++;
            while (isspace((unsigned char)*s)) s++;
            char *more = n ? find(name, path, place) : NULL;
            if (more) {
                int bad = look(more, place, depth + 1, what, room);
                free(more);
                if (bad) return 1;
            } else if (!is_lib || *s || !n) { snprintf(what, room, "the file %.200s, which is not there", name); return 1; }      /* .lib with one word begins a section */
        }
        line = next;
    }
    return 0;
}

int guard_file(const char *path, char *what, int room)
{
    files = 0;
    char *text = read_all(path);
    if (!text) { snprintf(what, room, "it cannot be read"); return 1; }
    int bad = look(text, path, 0, what, room);
    free(text);
    return bad;
}
