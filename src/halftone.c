// SPDX-License-Identifier: MIT
#include "halftone.h"

#include <stdlib.h>
#include <string.h>

// Threshold matrix of a 45 degree clustered-dot screen, computed rather than
// copied from a table: two dot centres per cell, pixels ranked by their
// distance to the nearest centre.
typedef struct { double key; unsigned index; } rank;

static int by_key(const void *a, const void *b) {
    const rank *x = a, *y = b;
    if (x->key != y->key) return x->key < y->key ? -1 : 1;
    return x->index < y->index ? -1 : 1;
}

static void build_screen(uint8_t *screen, unsigned n) {
    rank r[24 * 24];
    for (unsigned y = 0; y < n; y++)
        for (unsigned x = 0; x < n; x++) {
            double best = 1e9;
            const double centre[2] = {n * 0.25, n * 0.75};
            for (int c = 0; c < 2; c++) {
                double dx = abs((int)((x + 0.5 - centre[c]) * 2)) / 2.0;
                double dy = abs((int)((y + 0.5 - centre[c]) * 2)) / 2.0;
                if (dx > n / 2.0) dx = n - dx;
                if (dy > n / 2.0) dy = n - dy;
                if (dx * dx + dy * dy < best) best = dx * dx + dy * dy;
            }
            r[y * n + x] = (rank){best, y * n + x};
        }
    qsort(r, n * n, sizeof r[0], by_key);
    // Thresholds 0..254, so that 0 never prints and 255 always does.
    for (unsigned i = 0; i < n * n; i++)
        screen[r[i].index] = (uint8_t)(i * 255 / (n * n));
}

// Dots spread on paper, so mid tones come out much darker than their dot
// coverage. This curve compensates. Derived on 2026-11-28 from the gray patches
// of our test page, printed on a DCP-7030 (600 dpi, plain paper, clustered
// screen) and scanned on its own glass. Other resolutions, media and error
// diffusion use the same curve but have not been measured.
static void build_tone(uint8_t *tone) {
    static const struct { int in, out; } point[] = {
        {0, 0},     {36, 39},   {64, 57},   {96, 73},   {123, 90},  {147, 105},
        {175, 118}, {195, 134}, {219, 152}, {235, 172}, {255, 255},
    };
    for (int i = 0, k = 0; i < 256; i++) {
        while (i > point[k + 1].in) k++;
        int run = point[k + 1].in - point[k].in;
        int rise = point[k + 1].out - point[k].out;
        tone[i] = (uint8_t)(point[k].out + ((i - point[k].in) * rise + run / 2) / run);
    }
}

int psb_halftone_init(psb_halftone *h, psb_ht_mode mode, unsigned width, unsigned dpi) {
    memset(h, 0, sizeof *h);
    h->mode = mode;
    h->width = width;
    h->cell = dpi >= 1200 ? 16 : dpi >= 600 ? 8 : 6;
    build_screen(h->screen, h->cell);
    build_tone(h->tone);
    if (mode == PSB_HT_DIFFUSION) {
        h->error = calloc(2 * ((size_t)width + 2), sizeof *h->error);
        if (!h->error) return -1;
    }
    return 0;
}

void psb_halftone_line(psb_halftone *h, unsigned y, const uint8_t *in, uint8_t *out) {
    memset(out, 0, (h->width + 7) / 8);
    if (h->mode == PSB_HT_CLUSTERED) {
        const uint8_t *t = h->screen + (y % h->cell) * h->cell;
        for (unsigned x = 0; x < h->width; x++)
            if (h->tone[in[x]] > t[x % h->cell]) out[x >> 3] |= (uint8_t)(0x80 >> (x & 7));
        return;
    }
    // Floyd-Steinberg error diffusion.
    size_t stride = (size_t)h->width + 2;
    int16_t *cur = h->error + (y & 1) * stride + 1;
    int16_t *next = h->error + (~y & 1) * stride + 1;
    memset(next - 1, 0, stride * sizeof *next);
    for (unsigned x = 0; x < h->width; x++) {
        int level = h->tone[in[x]];
        int v = level + cur[x] / 16;
        int on = v >= 128;
        // Keep paper white and solid black free of diffused speckles.
        if (level == 0) on = 0;
        else if (level == 255) on = 1;
        else {
            int err = v - (on ? 255 : 0);
            cur[x + 1] += (int16_t)(err * 7);
            next[(int)x - 1] += (int16_t)(err * 3);
            next[x] += (int16_t)(err * 5);
            next[x + 1] += (int16_t)err;
        }
        if (on) out[x >> 3] |= (uint8_t)(0x80 >> (x & 7));
    }
}

void psb_halftone_free(psb_halftone *h) {
    free(h->error);
    h->error = NULL;
}
