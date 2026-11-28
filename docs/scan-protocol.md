# DCP-7030 scan protocol

Provenance: the starting hypothesis (vendor open request, `ESC I` / `ESC X`
text commands) came from general prior knowledge about Brother scanners held by
the AI assistant that wrote this code. No third-party source code was read or
copied. Everything stated below was then confirmed by talking to a real
DCP-7030.

## USB

Vendor 0x04f9, product 0x01ea, interface 1 (class 0xFF), bulk OUT 0x04, bulk
IN 0x83.

Session control uses vendor requests on the device (bmRequestType 0xC0):

| request | value | reply            | meaning       |
|---------|-------|------------------|---------------|
| 1       | 2     | `05 10 01 02 00` | open session  |
| 2       | 2     | `05 10 02 02 00` | close session |

A session that is not closed stays open: further open requests answer with
status `80` until it is closed.

## Commands

A command is `ESC`, a letter, LF, `KEY=VALUE` lines, then the byte 0x80.

### Query: `ESC I` with `R=<x>,<y>` and `M=<mode>`

Reply: 16 bit little-endian length, ASCII text
`xdpi,ydpi,2,width_mm,width_px,height_mm,height_px`.
Observed widths/heights: 100 dpi 816x1145, 150: 1232x1718, 200: 1648x2291,
300: 2480x3437, 400: 3296x4582, 600: 4960x6874. Asking for 1200 yields 600x1200.

### Scan: `ESC X`

    R=<x>,<y>
    M=CGRAY | GRAY64 | ERRDIF | TEXT     colour, grey, dithered, black/white
    C=NONE | RLENGTH
    B=50                                 brightness
    N=50                                 contrast
    U=OFF
    P=OFF
    A=left,top,right,bottom              pixels

### Cancel: `ESC R` without parameters

Sent during a scan, the device stops within about two seconds (some data is
still delivered) and accepts the next command at once. Closing the session
without it leaves the device unresponsive for about two minutes.

## Image data

A sequence of records, terminated by a single byte 0x80:
`type`, 16 bit little-endian length, data. One record is one line of one plane.

| type | content                                                  |
|------|----------------------------------------------------------|
| 0x40 | grey (8 bit) or black/white (1 bit, MSB first, 1 = black) |
| 0x42 | the same, PackBits compressed (seen for grey)            |
| 0x44, 0x48, 0x4c | first, second, third colour plane (taken as R, G, B) |

Colour data stayed uncompressed even with `C=RLENGTH`. The device may deliver a
few lines less than requested (1143 of 1145 at 100 dpi).

## Not yet verified

Effect of B and N, the order of the colour planes against a known colour
target, error replies, the scan key on the device.
