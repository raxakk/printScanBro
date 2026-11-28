#!/usr/bin/env python3
"""Decodes a captured/generated print job back into 1-bit rows, strictly.

usage: decode.py job.prn [job.ras]   (with a raster: compare pixels)
The format description is in docs/print-format.md.
"""
import re
import struct
import sys

INDENT = None  # left padding in bytes, detected from the first literal job line


def ext(body, pos, value, limit):
    """Adds extension bytes to a field that is at its maximum."""
    if value < limit:
        return value, pos
    while True:
        b = body[pos]
        pos += 1
        value += b
        if b != 255:
            return value, pos


def decode_block(body, stats, prev):
    """prev is the reference row; it carries over from the preceding block."""
    count = body[0] << 8 | body[1]
    pos, rows = 2, []
    for n in range(count):
        edits = body[pos]
        pos += 1
        if edits == 0xFF:
            prev = bytearray()
            rows.append(bytes())
            continue
        row = bytearray(prev or b'')
        at = 0
        for _ in range(edits):
            op = body[pos]
            pos += 1
            if op & 0x80:
                off, pos = ext(body, pos, op >> 5 & 3, 3)
                cnt, pos = ext(body, pos, op & 31, 31)
                data = bytes([body[pos]]) * (cnt + 2)
                pos += 1
            else:
                off, pos = ext(body, pos, op >> 3 & 15, 15)
                cnt, pos = ext(body, pos, op & 7, 7)
                data = bytes(body[pos:pos + cnt + 1])
                assert len(data) == cnt + 1, "literal runs past block"
                pos += cnt + 1
            at += off
            if len(row) < at:
                row.extend(bytes(at - len(row)))
            row[at:at + len(data)] = data
            at += len(data)
        stats['max_edits'] = max(stats.get('max_edits', 0), edits)
        stats['max_row'] = max(stats.get('max_row', 0), len(row))
        prev = row
        rows.append(bytes(row))
    assert pos == len(body), f"block has {len(body) - pos} unread bytes"
    return rows, prev


def decode(data):
    """Returns (list of pages, each a list of rows; text between; stats)."""
    pages, texts, stats = [], [], {}
    pos = 0
    while True:
        i = data.find(b'\x1b*b1030m', pos)
        if i < 0:
            texts.append(data[pos:])
            return pages, texts, stats
        texts.append(data[pos:i])
        pos = i + 8
        rows, prev = [], None
        while (m := re.compile(rb'(\d+)w').match(data, pos)):
            body = data[m.end():m.end() + int(m.group(1))]
            pos = m.end() + len(body)
            stats['max_block'] = max(stats.get('max_block', 0), len(body))
            stats['max_lines'] = max(stats.get('max_lines', 0), body[0] << 8 | body[1])
            new, prev = decode_block(body, stats, prev)
            rows += new
        assert data[pos:pos + 5] == b'1030M', data[pos:pos + 20]
        pos += 5
        pages.append(rows)


def raster_pages(path):
    """Reads an uncompressed (v3, little endian) 8-bit CUPS raster."""
    d = open(path, 'rb').read()
    assert d[:4] == b'3SaR', d[:4]
    pos = 4
    while pos < len(d):
        h = d[pos:pos + 1796]
        width, height = struct.unpack_from('<2I', h, 372)
        bpl = struct.unpack_from('<I', h, 392)[0]
        pos += 1796
        yield width, height, [d[pos + y * bpl:pos + y * bpl + width] for y in range(height)]
        pos += height * bpl


def pack(line):
    out = bytearray((len(line) + 7) // 8)
    for x, v in enumerate(line):
        if v >= 128:
            out[x >> 3] |= 0x80 >> (x & 7)
    return bytes(out)


if __name__ == '__main__':
    pages, texts, stats = decode(open(sys.argv[1], 'rb').read())
    print(f"pages={len(pages)} rows={[len(p) for p in pages]} stats={stats}")
    if len(sys.argv) > 2:
        for n, (width, height, lines) in enumerate(raster_pages(sys.argv[2])):
            rows, want = pages[n], [pack(l) for l in lines]
            # find the left padding from the pixels themselves
            indents = [i for i in range(0, 80) if all(
                (r[i:].rstrip(b'\0') == w.rstrip(b'\0') and not r[:i].strip(b'\0')) if r.strip(b'\0')
                else not w.strip(b'\0') for r, w in zip(rows, want))]
            print(f"page {n}: width={width} height={height} rows={len(rows)} matching indent={indents[:3]}")
