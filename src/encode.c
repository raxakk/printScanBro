// SPDX-License-Identifier: MIT
#include "encode.h"

#include <assert.h>
#include <string.h>

#define MAX_EDITS 254 // 255 marks a blank line
// Worst case of one encoded line: literals plus their headers.
#define MAX_LINE (2 * PSB_MAX_ROW + 64)
#define MIN_RUN 3     // shorter repeats are cheaper inside a literal

static uint8_t *put_extension(uint8_t *p, size_t value, size_t limit) {
    if (value < limit) return p;
    value -= limit;
    while (value >= 255) {
        *p++ = 255;
        value -= 255;
    }
    *p++ = (uint8_t)value;
    return p;
}

static size_t cap(size_t value, size_t limit) { return value < limit ? value : limit; }

static uint8_t *put_literal(uint8_t *p, size_t offset, const uint8_t *data, size_t len) {
    *p++ = (uint8_t)(cap(offset, 15) << 3 | cap(len - 1, 7));
    p = put_extension(p, offset, 15);
    p = put_extension(p, len - 1, 7);
    memcpy(p, data, len);
    return p + len;
}

static uint8_t *put_run(uint8_t *p, size_t offset, uint8_t value, size_t len) {
    *p++ = (uint8_t)(0x80 | cap(offset, 3) << 5 | cap(len - 2, 31));
    p = put_extension(p, offset, 3);
    p = put_extension(p, len - 2, 31);
    *p++ = value;
    return p;
}

static int blank(const uint8_t *row, size_t len) {
    for (size_t i = 0; i < len; i++)
        if (row[i]) return 0;
    return 1;
}

// Encodes row. With ref == NULL every byte of the line is written.
static size_t encode_line(uint8_t *out, const uint8_t *row, const uint8_t *ref, size_t len) {
    if (blank(row, len)) {
        *out = 0xFF;
        return 1;
    }
    uint8_t *p = out + 1;
    unsigned edits = 0;
    size_t at = 0; // end of the preceding edit
    size_t i = 0;
    while (i < len) {
        if (ref && row[i] == ref[i]) {
            i++;
            continue;
        }
        size_t end = i + 1; // end of the changed stretch
        while (end < len && !(ref && row[end] == ref[end])) end++;

        while (i < end) {
            if (edits == MAX_EDITS - 1) { // too fragmented: send the rest in one piece
                p = put_literal(p, i - at, row + i, len - i);
                edits++;
                out[0] = (uint8_t)edits;
                return (size_t)(p - out);
            }
            size_t run = 1;
            while (i + run < end && row[i + run] == row[i]) run++;
            if (run >= MIN_RUN) {
                p = put_run(p, i - at, row[i], run);
                i += run;
            } else {
                size_t j = i + run; // literal up to the next worthwhile run
                while (j < end && !(j + 2 < end && row[j] == row[j + 1] && row[j] == row[j + 2])) j++;
                p = put_literal(p, i - at, row + i, j - i);
                i = j;
            }
            at = i;
            edits++;
        }
    }
    out[0] = (uint8_t)edits;
    return (size_t)(p - out);
}

static void flush_block(psb_encoder *e) {
    if (!e->lines) return;
    fprintf(e->out, "%zuw", e->used + 2);
    fputc((int)(e->lines >> 8), e->out);
    fputc((int)(e->lines & 0xFF), e->out);
    fwrite(e->block, 1, e->used, e->out);
    e->used = 0;
    e->lines = 0;
}

void psb_page_begin(psb_encoder *e, FILE *out, size_t row_len) {
    assert(row_len <= PSB_MAX_ROW);
    e->out = out;
    e->row_len = row_len;
    e->used = 0;
    e->lines = 0;
    fputs("\033*b1030m", out);
}

void psb_page_line(psb_encoder *e, const uint8_t *row) {
    uint8_t line[MAX_LINE];
    // The first line of a block is written in full.
    size_t n = encode_line(line, row, e->lines ? e->prev : NULL, e->row_len);
    if (e->lines == PSB_MAX_LINES || e->used + n > PSB_MAX_BLOCK) {
        flush_block(e);
        n = encode_line(line, row, NULL, e->row_len);
    }
    memcpy(e->block + e->used, line, n);
    e->used += n;
    e->lines++;
    memcpy(e->prev, row, e->row_len);
}

void psb_page_end(psb_encoder *e) {
    flush_block(e);
    fputs("1030M\f", e->out);
}
