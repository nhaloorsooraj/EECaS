/* Turns a text into the squares of a barcode, with the Zint library as in KiCad.
 *   barcode <qr|microqr|datamatrix|code39|code128> <L|M|Q|H> <file with the text in UTF-8>
 * Prints "ok <rows> <columns>" and a line of 0 and 1 for each row, or "error <why>". */
#include <stdio.h>
#include <string.h>
#include "zint.h"

static int fail(const char *why) { printf("error %s\n", why); return 1; }

int main(int argc, char **argv)
{
    static const struct { const char *name; int symbology; } kinds[] = {
        { "qr", BARCODE_QRCODE }, { "microqr", BARCODE_MICROQR }, { "datamatrix", BARCODE_DATAMATRIX },
        { "code39", BARCODE_CODE39 }, { "code128", BARCODE_CODE128 } };
    static unsigned char text[8192];
    if (argc != 4) return fail("wrong arguments");
    int symbology = 0;
    for (size_t i = 0; i < sizeof kinds / sizeof kinds[0]; i++)
        if (!strcmp(argv[1], kinds[i].name)) symbology = kinds[i].symbology;
    const char *levels = "LMQH", *level = strchr(levels, argv[2][0]);
    if (!symbology || !argv[2][0] || !level) return fail("unknown kind or level");
    FILE *f = fopen(argv[3], "rb");
    if (!f) return fail("the text cannot be read");
    size_t n = fread(text, 1, sizeof text, f);
    fclose(f);
    if (!n) return fail("the text is empty");
    if (n == sizeof text) return fail("the text is too long");

    struct zint_symbol *s = ZBarcode_Create();
    if (!s) return fail("out of memory");
    s->symbology = symbology;
    s->input_mode = UNICODE_MODE;
    if (symbology == BARCODE_QRCODE || symbology == BARCODE_MICROQR) s->option_1 = (int)(level - levels) + 1;
    int ascii = 1;
    for (size_t i = 0; i < n; i++) if (text[i] > 127) ascii = 0;
    if (!ascii && (symbology == BARCODE_QRCODE || symbology == BARCODE_DATAMATRIX)) s->eci = 26; /* UTF-8 */
    if (ZBarcode_Encode(s, text, (int)n) >= ZINT_ERROR) {
        fail(s->errtxt);
        ZBarcode_Delete(s);
        return 1;
    }
    printf("ok %d %d\n", s->rows, s->width);
    for (int y = 0; y < s->rows; y++) {
        for (int x = 0; x < s->width; x++) putchar('0' + ((s->encoded_data[y][x >> 3] >> (x & 7)) & 1));
        putchar('\n');
    }
    ZBarcode_Delete(s);
    return 0;
}
