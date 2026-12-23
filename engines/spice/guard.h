/* Looks for what lets a circuit do more than calculate: ngspice's own commands can start programs and write files. */
#ifndef GUARD_H
#define GUARD_H
/* 0 if the file and everything that it includes is harmless. Otherwise 1, and `what` says why. */
int guard_file(const char *path, char *what, int room);
#endif
