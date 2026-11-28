CC ?= clang
CFLAGS ?= -O2
CFLAGS += -std=c11 -D_DARWIN_C_SOURCE -Wall -Wextra -Werror -mmacosx-version-min=13.0
# cups/raster.h is marked deprecated together with PPD drivers.
CFLAGS += -Wno-deprecated-declarations
ARCHS = -arch arm64 -arch x86_64

SRC = src/rastertopsb.c src/encode.c src/halftone.c src/status.c

all: build/rastertopsb build/commandtopsb build/mkraster ppds scan

ppds: | build
	python3 tools/make_ppds.py build/ppd

scan:
	swift build -c release

build:
	mkdir -p build

build/commandtopsb: src/commandtopsb.c src/status.c src/status.h | build
	$(CC) $(CFLAGS) $(ARCHS) src/commandtopsb.c src/status.c -lcups -o $@

build/rastertopsb: $(SRC) src/encode.h src/halftone.h src/status.h | build
	$(CC) $(CFLAGS) $(ARCHS) $(SRC) -lcups -lcupsimage -o $@

build/mkraster: tools/mkraster.c | build
	$(CC) $(CFLAGS) $< -lcups -lcupsimage -o $@

check: all
	cupstestppd -q -I filters build/ppd/*.ppd
	python3 tests/test_filter.py
	swift test

clean:
	rm -rf build .build

.PHONY: all ppds scan check clean
