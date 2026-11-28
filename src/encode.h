// SPDX-License-Identifier: MIT
// Encoder for the DCP-7030 raster blocks, see docs/print-format.md.
#ifndef PSB_ENCODE_H
#define PSB_ENCODE_H

#include <stddef.h>
#include <stdint.h>
#include <stdio.h>

#define PSB_MAX_ROW 1536    // bytes per line: covers 8.5 in at 1200 dpi plus indent
#define PSB_MAX_LINES 128   // lines per block
#define PSB_MAX_BLOCK 16000 // payload bytes per block

typedef struct {
    FILE *out;
    size_t row_len;
    size_t used; // bytes of line data in block
    unsigned lines;
    uint8_t prev[PSB_MAX_ROW];
    uint8_t block[PSB_MAX_BLOCK];
} psb_encoder;

// Starts the raster data of one page. row_len must be <= PSB_MAX_ROW.
void psb_page_begin(psb_encoder *e, FILE *out, size_t row_len);
// Adds one line of row_len bytes (1 bit per pixel, 1 = black).
void psb_page_line(psb_encoder *e, const uint8_t *row);
// Flushes the last block and leaves raster mode.
void psb_page_end(psb_encoder *e);

#endif
