#!/usr/bin/env python3
"""Runs the filter on synthetic rasters and decodes its output strictly."""
import os
import random
import socket
import struct
import subprocess
import sys
import threading

ROOT = os.path.join(os.path.dirname(__file__), '..')
sys.path.insert(0, os.path.join(ROOT, 'tools'))
from decode import decode, pack  # noqa: E402

FILTER = os.environ.get('FILTER', os.path.join(ROOT, 'build', 'rastertopsb'))
INDENT = {300: 4, 600: 9, 1200: 18}


def raster(pages, width, dpi=600, page=(595, 842), copies=1, media=0, tray=1, ints=(0, 0, 0, 0)):
    out = bytearray(b'3SaR')
    for lines in pages:
        h = bytearray(1796)
        struct.pack_into('<2I', h, 276, dpi, dpi)
        struct.pack_into('<I', h, 324, tray)
        struct.pack_into('<I', h, 340, copies)
        struct.pack_into('<2I', h, 352, *page)
        struct.pack_into('<3I', h, 372, width, len(lines), media)
        struct.pack_into('<5I', h, 384, 8, 8, width, 0, 3)  # 8 bit, black
        struct.pack_into('<I', h, 420, 1)
        struct.pack_into('<4I', h, 452, *ints)
        out += h + b''.join(lines)
    return bytes(out)


def run(data, title='test'):
    return subprocess.run([FILTER, '1', 'user', title, '1', ''], input=data, capture_output=True)


def check_status():
    """Feeds printer answers through a fake back channel (file descriptor 3)."""
    command = os.path.join(ROOT, 'build', 'commandtopsb')
    cases = (('10001', 'Bereit', ['marker-levels=-3'], ['+toner']),
             ('30000', 'Wenig Toner', ['marker-levels=10', '+toner-low-report'], ['+toner-empty']),
             ('30000', 'Toner bald leer', ['marker-levels=10', '+toner-low-report'], ['+toner-empty']),
             ('40000', 'Toner ersetzen', ['marker-levels=0', '+toner-empty-warning'], ['+toner-low']),
             ('40000', 'Toner tauschen', ['marker-levels=0', '+toner-empty-warning'], []),
             ('40000', 'Energiesparen', [], ['marker-levels', 'STATE']))
    for code, display, wanted, unwanted in cases:
        ours, theirs = socket.socketpair()

        def printer():
            asked = b''
            while b'INFO STATUS' not in asked:
                asked += proc.stdout.read1(100)
            ours.sendall(f'@PJL INFO STATUS\r\nCODE={code}\r\nDISPLAY="{display}"\r\n\f'.encode())

        # The shell puts our socket on descriptor 3, where CUPS has the back channel.
        fd = theirs.fileno()
        assert fd < 10
        proc = subprocess.Popen(['/bin/sh', '-c', f'exec "$0" "$@" 3<&{fd}', command, '1', 'u', 't', '1', ''],
                                stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                pass_fds=(fd,))
        proc.stdin.write(b'#CUPS-COMMAND\nReportLevels\n')
        proc.stdin.close()
        thread = threading.Thread(target=printer, daemon=True)
        thread.start()
        err = proc.stderr.read().decode()
        assert proc.wait(10) == 0, err
        for part in wanted:
            assert part in err, (display, part, err)
        for part in unwanted:
            assert part not in err, (display, part, err)
        ours.close()
        theirs.close()
    print('ok printer status')


def check_pixels(name, pages, width, dpi=600, page=(595, 842)):
    r = run(raster(pages, width, dpi, page))
    assert r.returncode == 0, (name, r.stderr)
    got, _, stats = decode(r.stdout)
    assert len(got) == len(pages), name
    assert stats.get('max_lines', 0) <= 128 and stats.get('max_block', 0) <= 16002, (name, stats)
    assert stats.get('max_edits', 0) <= 254, (name, stats)
    ind = INDENT[dpi]
    size = ((width + 7) // 8 + 1) & ~1
    for rows, lines in zip(got, pages):
        assert len(rows) == len(lines), name
        for y, (row, line) in enumerate(zip(rows, lines)):
            want = (bytes(ind) + pack(line).ljust(size, b'\0'))
            assert row.ljust(len(want), b'\0') == want, f'{name}: line {y} differs'
    print('ok', name, len(r.stdout), 'bytes')


def bw(rng, width, density):
    return bytes(255 if rng.random() < density else 0 for _ in range(width))


def main():
    rng = random.Random(7030)
    w = 4658
    white, black = bytes(w), b'\xff' * w
    check_pixels('white', [[white] * 300], w)
    check_pixels('black', [[black] * 300], w)
    check_pixels('alternating blank', [[white, black] * 100], w)
    check_pixels('noise', [[bw(rng, w, .5) for _ in range(200)]], w)
    base = bw(rng, w, .3)
    lines = []
    for _ in range(300):  # small changes between neighbouring lines
        b = bytearray(base)
        for _ in range(rng.randrange(6)):
            at = rng.randrange(w - 40)
            b[at:at + 32] = (b'\xff' if rng.random() < .5 else b'\0') * 32
        base = bytes(b)
        lines.append(base)
    check_pixels('deltas', [lines], w)
    stripes = (b'\xff' * 8 + bytes(8)) * 300
    check_pixels('many edits', [[bytes(4800), stripes] * 20], 4800)
    check_pixels('two pages', [[black] * 130, [white] * 5 + [black]], w)
    check_pixels('300 dpi', [[bw(rng, 2329, .5) for _ in range(50)]], 2329, 300)
    check_pixels('1200 dpi', [[bw(rng, 9900, .5) for _ in range(50)] + [b'\xff' * 9900]], 9900, 1200)
    check_pixels('narrow', [[b'\xff', b'\0', b'\xff']], 1)

    r = run(raster([[white]], w, copies=3, media=2, tray=2, ints=(1, 1, 1, 0), page=(612, 792)), 'a"b\n\x1b')
    for part in (b'JOB NAME="ab"', b'ECONOMODE = ON', b'LESSPAPERCURL=ON', b'FIXINTENSITYUP=ON',
                 b'MEDIATYPE=THICK\n', b'PAPER = LETTER\n', b'\x1bE\x1b&l2H\x1b&l1X\x1b*b1030m', b'RESOLUTION = 600'):
        assert part in r.stdout, part
    r = run(raster([[bytes(9317)]], 9317, 1200))
    assert b'RAS1200MODE = TRUE' in r.stdout and b'RESOLUTION' not in r.stdout
    # Custom sizes: the smallest size that holds the page, else the least overhang.
    for page, name in (((600, 1000), b'LEGAL'), ((354, 499), b'A5'), ((595, 1148), b'A4LONG'),
                       ((612, 1100), b'A4LONG'), ((612, 1148), b'A4LONG')):
        r = run(raster([[white]], w, page=page))
        assert b'PAPER = ' + name + b'\n' in r.stdout, (page, name)
    assert b'WARNING' in r.stderr
    # Job settings come from page 1: other sizes are warned about, other resolutions refused.
    a4, letter = raster([[white]], w), raster([[white]], w, page=(612, 792))
    r = run(a4 + a4[4:])
    assert r.returncode == 0 and b'WARNING' not in r.stderr, r.stderr
    r = run(a4 + letter[4:])
    assert r.returncode == 0 and b'WARNING: Page 2' in r.stderr and len(decode(r.stdout)[0]) == 2, r.stderr
    r = run(a4 + raster([[bytes(2329)]], 2329, 300)[4:])
    assert r.returncode == 1 and b'same resolution' in r.stderr and r.stdout.endswith(b'\x1b%-12345X')
    print('ok job options')

    # Grey ramps: coverage must follow the tone curve for both halftone methods.
    # Samples of the curve in src/halftone.c: input level -> dot coverage.
    tone = {0: 0, 32: 35, 64: 57, 128: 93, 192: 132, 224: 158, 255: 255}
    for mode in (0, 1):
        last = -1.0
        for level in (0, 32, 64, 128, 192, 224, 255):
            r = run(raster([[bytes([level]) * 800] * 96], 800, ints=(0, 0, 0, mode)))
            rows = decode(r.stdout)[0][0]
            dots = sum(bin(int.from_bytes(row, 'big')).count('1') for row in rows) / (800 * 96)
            assert abs(dots - tone[level] / 255) < .04 and dots >= last, (mode, level, dots)
            last = dots
        print('ok halftone mode', mode)

    good = raster([[black] * 10], w)
    for name, data in (('empty', b''), ('garbage', b'x' * 100), ('truncated', good[:-1000])):
        r = run(data)
        assert r.returncode == 1 and b'ERROR' in r.stderr, (name, r.returncode, r.stderr)
    assert run(good[:-1000]).stdout.endswith(b'\x1b%-12345X'), 'truncated job must be closed'
    for name, data in (('too wide', raster([[bytes(20000)]], 20000)), ('odd dpi', raster([[white]], w, 450))):
        assert run(data).returncode == 1, name
    print('ok bad input')
    check_status()


if __name__ == '__main__':
    main()
