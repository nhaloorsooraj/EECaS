/* test.c - circuits that guard.c has to let through, and others that it has to stop. */
#include <stdio.h>
#include <string.h>
#include "guard.h"

static char folder[1024];
static int failed;

static void put(const char *name, const char *text)
{
    char path[1200];
    snprintf(path, sizeof path, "%s/%s", folder, name);
    FILE *f = fopen(path, "wb");
    if (!f || fputs(text, f) < 0 || fclose(f)) { printf("cannot write %s\n", path); failed++; }
}
static void check(int stopped, const char *text)
{
    char path[1200], what[512] = "";
    put("guard_a.cir", text);
    snprintf(path, sizeof path, "%s/guard_a.cir", folder);
    if (guard_file(path, what, sizeof what) == stopped) return;
    printf("FAIL %s: %s (%s)\n", stopped ? "let through" : "stopped", text, what);
    failed++;
}

int main(int argc, char **argv)
{
    snprintf(folder, sizeof folder, "%s", argc > 1 ? argv[1] : ".");
    put("guard_good.lib", "* models\r\n*######## NPN ########\r\n*#\r\n.lib fast\n.model n npn\n.endl\n");
    put("guard_bad.lib", ".model n npn\n.CONTROL\nshell x\n.endc\n");
    put("guard_ring.lib", ".include guard_ring.lib\n");
    check(0, "title\nR1 a 0 1k\n* .control in a comment\n.op\n.end\n");
    check(0, "title\n.include \"guard_good.lib\"\n.end\n");
    check(0, "title\n.lib 'guard_good.lib' fast\n.lib fast\n.endl\n");
    check(1, "title\n.control\nshell x\n.endc\n");
    check(1, "title\r  \t.Control\rshell x\r");
    check(1, "title\n*#shell x\n");
    check(1, "title\n*# shell x\n");
    check(1, "title\n*###;shell x\n");
    check(1, "title\n.inc guard_bad.lib\n");
    check(1, "title\n.LIB guard_bad.lib\n");
    check(1, "title\n.include guard_ring.lib\n");
    check(1, "title\n.include guard_none.lib\n");
    check(1, "title\n.include\n+ guard_bad.lib\n");
    check(1, "title\n.lib\n+ guard_bad.lib x\n");
    check(1, "title\n.model p D_Process(process_file=\"x\")\n");
    puts(failed ? "FAILED" : "ALL PASSED");
    return failed != 0;
}
