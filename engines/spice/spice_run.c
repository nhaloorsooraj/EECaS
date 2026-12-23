/*
 * spice_run.c - runs one simulation with ngspice, which is loaded as a library when it is needed.
 *
 *   spice_run <ngspice.dll or libngspice.so> <folder of the .cm files or -> <netlist> <results> [command ...]
 *
 * A program of its own, so that a simulation can be stopped at any time and a crash takes nothing with it.
 * Circuits with commands for ngspice are refused, unless SPICE_ALLOW_COMMANDS is set: see guard.h.
 * On stdout: "say <text>" and "at <progress in percent>". The results are a text head, one line per plot and vector,
 * an empty line, and then the numbers as doubles in the same order (real, or pairs of real and imaginary).
 */
#include <ctype.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "guard.h"
#ifdef _WIN32
#include <windows.h>
/* The libraries next to it are only found when its path is complete and has backslashes. */
static void *load(const char *path)
{
    char whole[MAX_PATH];
    DWORD n = GetFullPathNameA(path, sizeof whole, whole, NULL);
    return n && n < sizeof whole ? (void *)LoadLibraryExA(whole, NULL, LOAD_WITH_ALTERED_SEARCH_PATH) : NULL;
}
#define LOAD(path) load(path)
#define FIND(lib, name) ((void *)GetProcAddress((HMODULE)(lib), name))
#else
#include <dirent.h>
#include <dlfcn.h>
#define LOAD(path) dlopen(path, RTLD_NOW | RTLD_GLOBAL)
#define FIND(lib, name) dlsym(lib, name)
#endif

/* The part of ngspice's sharedspice.h that is used here. */
typedef struct { double re, im; } complex_t;
typedef struct { char *name; int type; short flags; double *real; complex_t *complex; int length; } vector_t;
#define IS_COMPLEX 2
typedef int (*text_fn)(char *, int, void *);
typedef int (*exit_fn)(int, bool, bool, int, void *);
typedef int (*data_fn)(void *, int, int, void *);
typedef int (*plan_fn)(void *, int, void *);
typedef int (*busy_fn)(bool, int, void *);

static int (*init)(text_fn, text_fn, exit_fn, data_fn, plan_fn, busy_fn, void *);
static int (*command)(char *);
static char *(*current_plot)(void);
static char **(*all_plots)(void);
static char **(*all_vectors)(char *);
static vector_t *(*vector_info)(char *);

static bool stopped;                          /* ngspice wants to be unloaded: nothing can be asked any more */
static const char *results;

static int on_text(char *text, int id, void *user)
{
    (void)id; (void)user;
    const char *plain = strncmp(text, "stdout ", 7) == 0 || strncmp(text, "stderr ", 7) == 0 ? text + 7 : text;
    if (*plain) { printf("%s %s\n", strncmp(text, "stderr", 6) == 0 ? "error" : "say", plain); fflush(stdout); }
    return 0;
}
static int on_state(char *text, int id, void *user)
{
    (void)id; (void)user;
    const char *mark = strchr(text, '%');
    if (!mark) return 0;
    const char *from = mark;
    while (from > text && (isdigit((unsigned char)from[-1]) || from[-1] == '.')) from--;
    printf("at %.*s\n", (int)(mark - from), from);
    fflush(stdout);
    return 0;
}
static int on_exit_wish(int status, bool now, bool quit, int id, void *user)
{
    (void)now; (void)quit; (void)id; (void)user;
    stopped = true;
    printf("error the simulator stopped (%d)\n", status);
    fflush(stdout);
    exit(3);
}
static int on_data(void *v, int n, int id, void *user) { (void)v; (void)n; (void)id; (void)user; return 0; }
static int on_plan(void *v, int id, void *user) { (void)v; (void)id; (void)user; return 0; }
static int on_busy(bool idle, int id, void *user) { (void)idle; (void)id; (void)user; return 0; }

static void load_models(const char *folder)
{
    char line[4096];
#ifdef _WIN32
    WIN32_FIND_DATAA found;
    snprintf(line, sizeof line, "%s/*.cm", folder);
    HANDLE all = FindFirstFileA(line, &found);
    if (all == INVALID_HANDLE_VALUE) return;
    do { snprintf(line, sizeof line, "codemodel %s/%s", folder, found.cFileName); command(line); } while (FindNextFileA(all, &found));
    FindClose(all);
#else
    DIR *all = opendir(folder);
    if (!all) return;
    for (struct dirent *e; (e = readdir(all));) {
        size_t n = strlen(e->d_name);
        if (n > 3 && strcmp(e->d_name + n - 3, ".cm") == 0) { snprintf(line, sizeof line, "codemodel %s/%s", folder, e->d_name); command(line); }
    }
    closedir(all);
#endif
}

/* All plots but the constants, the oldest first. ngspice lists the newest first. */
static int save(void)
{
    FILE *f = fopen(results, "wb");
    if (!f) { printf("error cannot write %s\n", results); return 1; }
    char **plots = all_plots();
    int count = 0;
    while (plots && plots[count]) count++;
    for (int pass = 0; pass < 2; pass++) {
        for (int p = count - 1; p >= 0; p--) {
            if (strcmp(plots[p], "const") == 0) continue;
            if (pass == 0) fprintf(f, "plot %s\n", plots[p]);
            char **names = all_vectors(plots[p]);
            for (int k = 0; names && names[k]; k++) {
                char full[2048];
                snprintf(full, sizeof full, "%s.%s", plots[p], names[k]);
                vector_t *v = vector_info(full);
                bool complex = v && (v->flags & IS_COMPLEX) && v->complex;
                if (!v || v->length <= 0 || (!complex && !v->real)) continue;
                if (pass == 0) fprintf(f, "%s %d %d %s\n", complex ? "complex" : "real", v->type, v->length, names[k]);
                else if (complex) fwrite(v->complex, sizeof(complex_t), (size_t)v->length, f);
                else fwrite(v->real, sizeof(double), (size_t)v->length, f);
            }
        }
        if (pass == 0) fputc('\n', f);
    }
    if (fclose(f)) { printf("error cannot write %s\n", results); return 1; }
    return 0;
}

/* Line by line, since the command "source" takes no path with spaces in it. */
static bool read_circuit(const char *path, int (*circuit)(char **))
{
    FILE *f = fopen(path, "rb");
    if (!f) return false;
    char **lines = NULL, *text = NULL;
    size_t size = 0, room = 0, count = 0;
    do {
        room = room ? room * 2 : 1 << 16;
        text = realloc(text, room + 1);
        if (!text) exit(2);
        size += fread(text + size, 1, room - size, f);
    } while (size == room);
    fclose(f);
    text[size] = 0;
    for (char *at = text; at && *at;) {
        char *end = strchr(at, '\n');
        if (end) { *end = 0; if (end > at && end[-1] == '\r') end[-1] = 0; }
        lines = realloc(lines, (count + 2) * sizeof *lines);
        if (!lines) exit(2);
        lines[count++] = at;
        lines[count] = NULL;
        at = end ? end + 1 : NULL;
    }
    bool ok = count && circuit(lines) == 0;
    free(lines);
    free(text);
    return ok;
}

int main(int argc, char **argv)
{
    if (argc < 5) { fprintf(stderr, "usage: spice_run <ngspice library> <folder of .cm files or -> <netlist> <results> [command ...]\n"); return 2; }
    results = argv[4];
    char what[512];
    if (!getenv("SPICE_ALLOW_COMMANDS") && guard_file(argv[3], what, sizeof what)) {
        printf("error not started, because the circuit has %s. Such commands can start programs and write files. Edit > Preferences allows them\n", what);
        return 1;
    }
    void *lib = LOAD(argv[1]);
    if (!lib) { printf("error cannot load %s\n", argv[1]); return 2; }
#define GET(to, name) *(void **)&to = FIND(lib, name); if (!to) { printf("error %s is not in ngspice\n", name); return 2; }
    GET(init, "ngSpice_Init") GET(command, "ngSpice_Command") GET(current_plot, "ngSpice_CurPlot")
    GET(all_plots, "ngSpice_AllPlots") GET(all_vectors, "ngSpice_AllVecs") GET(vector_info, "ngGet_Vec_Info")
    int (*circuit)(char **);
    GET(circuit, "ngSpice_Circ")
    init(on_text, on_state, on_exit_wish, on_data, on_plan, on_busy, NULL);
    command("set noaskquit");
    command("set nomoremode");
    command("set ngbehavior=ltpsa");          /* models written for LTspice and PSpice are read too */
    if (strcmp(argv[2], "-") != 0) load_models(argv[2]);
    if (!read_circuit(argv[3], circuit)) { printf("error the netlist has a mistake\n"); return 1; }
    bool ok = true;
    if (argc == 5) ok = command("run") == 0;
    for (int i = 5; i < argc; i++) ok = command(argv[i]) == 0 && ok;
    int bad = stopped ? 1 : save();
    fflush(stdout);
    return bad ? bad : ok ? 0 : 1;
}
