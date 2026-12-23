/*
 * part_model - reads 3D models of parts for the workbench.
 *
 *   part_model mesh in.step out.msh       .step .stp .wrl: triangles with colours, in mm. Prints how many
 *   part_model iges in.step out.igs     the same bodies as surfaces with edges, for programs that read no STEP, see iges.c
 *   part_model join out.step board.step parts.txt     puts the STEP files of the parts into that of the board, see join.c
 */
#include "faces.h"
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define WRL_UNIT 2.54      /* KiCad's VRML files count in tenths of an inch */

static char *load(const char *path, size_t *size)
{
	FILE *f = fopen(path, "rb");
	if (!f) return NULL;
	fseek(f, 0, SEEK_END);
	long n = ftell(f);
	rewind(f);
	char *text = malloc((size_t)n + 1);
	*size = text ? fread(text, 1, (size_t)n, f) : 0;
	if (text) text[*size] = 0;
	fclose(f);
	return text;
}

int main(int argc, char **argv)
{
	if (argc == 5 && !strcmp(argv[1], "join")) return !join_step(argv[2], argv[3], argv[4]);
	int iges = argc == 4 && !strcmp(argv[1], "iges");
	if (argc != 4 || (!iges && strcmp(argv[1], "mesh"))) {
		fprintf(stderr, "part_model mesh in.step out.msh\npart_model iges in.step out.igs\npart_model join out.step board.step parts.txt\n");
		return 2;
	}
	size_t size;
	char *text = load(argv[2], &size);
	if (!text) { fprintf(stderr, "cannot read %s\n", argv[2]); return 1; }
	if (iges) {
		iges_start();
		read_step(text, size);
		int faces = iges_write(argv[3], argv[2]);
		if (faces <= 0) { fprintf(stderr, "%s %s\n", faces ? "cannot write" : "no bodies for", argv[3]); return 1; }
		printf("%d faces\n", faces);
		return 0;
	}
	int is_step = strstr(text, "ISO-10303-21") != NULL;
	if (!(is_step ? read_step(text, size) : read_wrl(text, size))) { fprintf(stderr, "no model in %s\n", argv[2]); return 1; }
	if (!mesh_write(argv[3], is_step ? 1 : WRL_UNIT)) { fprintf(stderr, "cannot write %s\n", argv[3]); return 1; }
	printf("%d triangles\n", mesh_count());
	return 0;
}
