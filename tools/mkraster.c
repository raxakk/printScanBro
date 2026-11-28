/* Writes synthetic one-page CUPS rasters, using the header of a template raster.
 * usage: mkraster template.ras out.ras pattern [pages] */
#include <cups/raster.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static void render(const char *p, unsigned y, unsigned char *l, unsigned w, unsigned h) {
    memset(l, 0, w);
    if (!strcmp(p, "black")) memset(l, 255, w);
    else if (!strcmp(p, "dot") && y == 100) l[800] = 255;          /* one pixel */
    else if (!strcmp(p, "line") && y == 100) memset(l, 255, w);    /* one full row */
    else if (!strcmp(p, "bar") && y == 100) memset(l + 800, 255, 80);
    else if (!strcmp(p, "twolines") && (y == 100 || y == 101)) memset(l + 800, 255, 80);
    else if (!strcmp(p, "change") && (y == 100 || y == 101)) {     /* second row differs by 8 px */
        memset(l + 800, 255, 80);
        if (y == 101) memset(l + 1200, 255, 8);
    } else if (!strcmp(p, "noise") && y >= 100 && y < 400) {       /* incompressible, 1-bit */
        unsigned s = y * 2654435761u;
        for (unsigned x = 0; x < w; x++) { s = s * 1103515245u + 12345u; l[x] = (s >> 16 & 1) ? 255 : 0; }
    } else if (!strcmp(p, "ramp") && y >= 100 && y < 612) {        /* grey levels, for dithering */
        for (unsigned x = 0; x < w && x < 4096; x++) l[x] = x / 16;
    } else if (!strcmp(p, "corners")) {
        if (y < 8) { memset(l, 255, 8); memset(l + w - 8, 255, 8); }
        if (y >= h - 8) { memset(l, 255, 8); memset(l + w - 8, 255, 8); }
    }
}

int main(int argc, char **argv) {
    if (argc < 4) return 2;
    int in = open(argv[1], O_RDONLY), out = open(argv[2], O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (in < 0 || out < 0) { perror("open"); return 1; }
    cups_raster_t *ri = cupsRasterOpen(in, CUPS_RASTER_READ);
    cups_raster_t *ro = cupsRasterOpen(out, CUPS_RASTER_WRITE);
    cups_page_header2_t h;
    if (!cupsRasterReadHeader2(ri, &h)) return 1;
    int pages = argc > 4 ? atoi(argv[4]) : 1;
    unsigned char *l = malloc(h.cupsBytesPerLine);
    for (int n = 0; n < pages; n++) {
        cupsRasterWriteHeader2(ro, &h);
        for (unsigned y = 0; y < h.cupsHeight; y++) {
            render(argv[3], y, l, h.cupsWidth, h.cupsHeight);
            cupsRasterWritePixels(ro, l, h.cupsBytesPerLine);
        }
    }
    cupsRasterClose(ro);
    cupsRasterClose(ri);
    return 0;
}
