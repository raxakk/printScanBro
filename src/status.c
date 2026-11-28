// SPDX-License-Identifier: MIT
// The DCP-7030 reports no toner percentage, only a status code and the text on
// its display, for example:
//   @PJL INFO STATUS / CODE=40000 / DISPLAY="Energiesparen" / ONLINE=TRUE
// Toner warnings are recognised by the display text. That rule has not been seen
// with a low cartridge yet.
#include "status.h"

#include <ctype.h>
#include <fcntl.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// Code seen while the device sleeps. It then hides any warning.
#define CODE_SLEEP 40000

int psb_has_back_channel(void) { return fcntl(3, F_GETFD) != -1; }

static int has_any(const char *text, const char *const *words) {
    for (; *words; words++)
        if (strstr(text, *words)) return 1;
    return 0;
}

// Reasons as CUPS itself reports supplies: low is a report, empty a warning.
#define TONER_LOW "toner-low-report"
#define TONER_EMPTY "toner-empty-warning"

static void report(int code, const char *display) {
    // "Toner bald leer" is low, although it contains "leer".
    static const char *const low_words[] = {"low", "near", "soon", "wenig", "bald", "niedrig", NULL};
    static const char *const empty_words[] = {"replace", "empty", "end", "ersetz", "leer", "wechs", "tausch", NULL};
    char lower[128];
    size_t n = 0;
    for (; display[n] && n + 1 < sizeof lower; n++) lower[n] = (char)tolower((unsigned char)display[n]);
    lower[n] = '\0';

    int toner = strstr(lower, "toner") != NULL;
    fprintf(stderr, "DEBUG: printer status %d \"%s\"\n", code, display);
    if (!toner && code == CODE_SLEEP) return; // nothing known: keep the last state

    int empty = toner && !has_any(lower, low_words) && has_any(lower, empty_words);
    fprintf(stderr, "ATTR: marker-names=Toner\n");
    fprintf(stderr, "ATTR: marker-types=toner\n");
    fprintf(stderr, "ATTR: marker-colors=#000000\n");
    fprintf(stderr, "ATTR: marker-low-levels=10\n");
    fprintf(stderr, "ATTR: marker-high-levels=100\n");
    // -3 means "some left". 10 and 0 stand for the two warnings, not a measurement.
    fprintf(stderr, "ATTR: marker-levels=%d\n", empty ? 0 : toner ? 10 : -3);
    fprintf(stderr, "STATE: -" TONER_LOW "," TONER_EMPTY "\n");
    if (toner) fprintf(stderr, "STATE: +%s\n", empty ? TONER_EMPTY : TONER_LOW);
}

// Reads from the back channel, waiting at most `ms`. cupsBackChannelRead is not
// used: when its timeout expires it can still block in read().
static ssize_t back_read(char *buffer, size_t size, int ms) {
    struct pollfd p = {.fd = 3, .events = POLLIN};
    if (poll(&p, 1, ms) <= 0) return -1;
    return read(3, buffer, size);
}

int psb_report_status(void) {
    // Drop old data so that we read the answer to this question.
    char reply[1024];
    for (int i = 0; i < 16 && back_read(reply, sizeof reply, 0) > 0; i++) {}
    fputs("\033%-12345X@PJL \r\n@PJL INFO STATUS\r\n\033%-12345X", stdout);
    if (fflush(stdout)) return -1;

    size_t n = 0;
    while (n + 1 < sizeof reply) {
        ssize_t got = back_read(reply + n, sizeof reply - 1 - n, 3000);
        if (got <= 0) break;
        n += (size_t)got;
        if (memchr(reply, '\f', n)) break; // a form feed ends the answer
    }
    reply[n] = '\0';

    const char *code = strstr(reply, "CODE=");
    const char *text = strstr(reply, "DISPLAY=\"");
    if (!code || !text) return -1;
    char display[128];
    text += strlen("DISPLAY=\"");
    snprintf(display, sizeof display, "%.*s", (int)strcspn(text, "\"\r\n"), text);
    report(atoi(code + strlen("CODE=")), display);
    return 0;
}
