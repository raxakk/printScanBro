# DCP-7030 print data format

All statements below come from our own observations: synthetic CUPS rasters
(`tools/mkraster.c`) and option variations (`tools/capture_options.sh`) were run
through the vendor filter installed on a Mac, and its output was analysed.
No vendor code was decompiled or disassembled, and no third-party driver source
was used. `tools/decode.py` implements this description and reproduces the
black/white input pages bit for bit from the captured jobs.

## Job structure

    ESC %-12345X @PJL
    @PJL SET HOLD=OFF
    @PJL JOB NAME="..."
    @PJL SET RAS1200MODE = OFF            TRUE for 1200 dpi
    @PJL SET RESOLUTION = 600             300 | 600; omitted for 1200 dpi
    @PJL SET ECONOMODE = OFF|ON           toner save
    @PJL SET LESSPAPERCURL=OFF|ON
    @PJL SET FIXINTENSITYUP=OFF|ON
    @PJL SET MEDIATYPE=REGULAR
    @PJL SET ORIENTATION = PORTRAIT
    @PJL SET PAPER = A4
    @PJL SET PAGEPROTECT = AUTO
    @PJL ENTER LANGUAGE = PCL
    ESC E
    ESC &l1h1001H                         tray;  ESC &l2H = manual feed
    per page:  ESC &l<copies>X  ESC *b1030m  <blocks>  1030M  FF
                                          (printScanBro always sends 1 copy)
    ESC %-12345X @PJL
    @PJL EOJ NAME="..."
    ESC %-12345X

All line ends are LF.

MEDIATYPE values: REGULAR, THIN, THICK, THICK2 (thicker and bond),
TRANSPARENCY, ENVELOPES, ENVTHICK, ENVTHIN, RECYCLED.

PAPER values: A4, LETTER, LEGAL, EXECUTIVE, A5, A6, B5 (ISO), JISB5, DL, C5,
COM10, MONARCH, DLL (DL long edge), A4LONG, POSTCARD.

## Raster blocks

Each block is written as `<length>w<payload>`; the next one follows directly.
The payload starts with the number of lines (16 bit, big endian), then the
lines. Observed limits: 128 lines and about 16 KiB per block.

A line starts with one byte:

* `FF`: blank line.
* `00`: identical to the previous line.
* `n`: n edit operations applied to the previous line. The previous line
  carries over from one block to the next.

Pixels are 1 bit, MSB first, 1 = black.

Each edit first skips `offset` unchanged bytes (counted from the end of the
preceding edit), then writes:

| first byte | kind    | offset bits     | count bits       | followed by      |
|------------|---------|-----------------|------------------|------------------|
| `0ooooccc` | literal | 4 (max 15)      | 3, length = c+1  | `length` bytes   |
| `1ooccccc` | run     | 2 (max 3)       | 5, length = c+2  | 1 byte, repeated |

(A run byte is `1`, two offset bits, five count bits.)

A field holding its maximum is extended by further bytes which are added to it,
as long as each byte is 255. Offset extension bytes come first, then count
extension bytes, then the data.

## Page geometry

The raster covers the imageable area (margins: 18 pt left and right, 12 pt top
and bottom). In the job, each line is shifted right by a fixed number of zero
bytes: 4 at 300 dpi, 9 at 600 dpi, 18 at 1200 dpi. There is no vertical shift.
