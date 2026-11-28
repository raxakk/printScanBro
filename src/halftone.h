// SPDX-License-Identifier: MIT
// Converts 8-bit coverage (0 = white, 255 = black) to 1-bit.
#ifndef PSB_HALFTONE_H
#define PSB_HALFTONE_H

#include <stddef.h>
#include <stdint.h>

typedef enum { PSB_HT_CLUSTERED = 0, PSB_HT_DIFFUSION = 1 } psb_ht_mode;

typedef struct {
    psb_ht_mode mode;
    unsigned width;
    unsigned cell;     // edge of the halftone cell in device pixels
    uint8_t screen[24 * 24];
    uint8_t tone[256]; // requested coverage -> printed dot coverage
    int16_t *error;    // two rows, used by error diffusion
} psb_halftone;

// dpi selects the cell size. Returns 0 on success.
int psb_halftone_init(psb_halftone *h, psb_ht_mode mode, unsigned width, unsigned dpi);
// Converts line y. out receives (width + 7) / 8 bytes.
void psb_halftone_line(psb_halftone *h, unsigned y, const uint8_t *in, uint8_t *out);
void psb_halftone_free(psb_halftone *h);

#endif
