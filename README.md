# printScanBro

[![CI](https://github.com/raxakk/printScanBro/actions/workflows/ci.yml/badge.svg)](https://github.com/raxakk/printScanBro/actions/workflows/ci.yml)

An independent, open-source driver for the Brother DCP-7030 on current macOS,
native on Apple Silicon. Not made, supported or endorsed by Brother. "Brother"
is a trademark of its owner and is only used to name the supported device.

## Status

| Function                | State                                                     |
|-------------------------|-----------------------------------------------------------|
| Printing                | works, grey tones calibrated on paper                     |
| Scanning (command line) | works: colour, grey, black/white, 100-600 dpi             |
| Scanning in macOS apps  | works through a local AirScan service (Image Capture etc.) |
| Toner warnings          | implemented, not yet seen with a low cartridge            |
| Scan key on the device  | not supported                                             |

Requirements: macOS 13 or later, Apple Silicon (Intel should work, untested),
a USB connection, and the Xcode command line tools for building. There is no
installer package: the driver is built and installed from source, and
`install.sh` makes it the default printer.

Print options: paper sizes including custom, 300/600/1200 dpi, media type,
manual feed, toner save, reduce paper curl, improve toner fixing, copies, and
two halftoning methods.

## Models

Tested: **DCP-7030**. The installer also accepts the models in
[ppd/models.txt](ppd/models.txt), which are **untested**: Brother's own package
uses the same print filter for them. Scanning is tried on any Brother device
with the same USB interface layout, also untested beyond the DCP-7030. Only USB
is supported. Reports from owners of these models are welcome.

## Build, test, install

    make
    make check
    sudo ./install.sh          # default print queue and scan service
    sudo ./install.sh remove

Brother's old scanner module keeps the scanner busy while Image Capture is open,
so scanning through printScanBro fails as long as it is installed.

Take Brother's old driver out of service (moved to a backup folder,
nothing is deleted):

    ./tools/remove-brother-driver.sh list
    sudo ./tools/remove-brother-driver.sh
    sudo ./tools/remove-brother-driver.sh restore

Brother's driver folder and scanner module also serve other Brother devices. If
one of them still has a print queue (another model, or a network connection),
the script changes nothing unless it is run with `force`; that queue is then
removed and backed up as well.

## Scanning

    .build/release/psbscan --dpi 300 --mode color page.pdf
    .build/release/psbscan --help

For macOS apps, start the local service and leave it running:

    .build/release/psbscand

It offers the scanner as an eSCL (AirScan) device named "Brother DCP-7030
(printScanBro)" to this Mac only: it listens on the loopback addresses, port
8730, and rejects requests from web pages. Other users and programs on the same
Mac can reach it. `install.sh` starts it at every login; there is no installer package yet.
With several users logged in at once, the first one's service serves all of
them; the others take over when the port becomes free.

The protocol is described in [docs/scan-protocol.md](docs/scan-protocol.md).

If scanning fails, the service says why in the macOS log:

    log show --last 10m --predicate 'subsystem == "io.github.raxakk.printscanbro"'

## Toner warnings

The DCP-7030 reports no toner percentage. printScanBro reads the status code and
display text (`@PJL INFO STATUS`) before each print job and on the CUPS command
`ReportLevels`, and sets `toner-low-report` or `toner-empty-warning` from the
display text. This has not been observed with a low cartridge yet.

## How the print format was determined

See [docs/print-format.md](docs/print-format.md). The code was written from
those observations. Vendor files are not part of this repository, and the
captured jobs in `captures/` are not committed.

## License

MIT, see [LICENSE](LICENSE).
