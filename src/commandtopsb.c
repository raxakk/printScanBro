// SPDX-License-Identifier: MIT
// CUPS filter for command files (application/vnd.cups-command). Only
// ReportLevels is supported.
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <strings.h>

#include "status.h"

int main(int argc, char **argv) {
    if (argc != 6 && argc != 7) {
        fprintf(stderr, "Usage: %s job user title copies options [file]\n", argv[0]);
        return 1;
    }
    int back = psb_has_back_channel();
    signal(SIGPIPE, SIG_IGN);
    FILE *in = argc == 7 ? fopen(argv[6], "r") : stdin;
    if (!in) {
        perror("ERROR: Unable to open command file");
        return 1;
    }
    char line[256];
    while (fgets(line, sizeof line, in)) {
        line[strcspn(line, "\r\n")] = '\0';
        if (!*line || *line == '#') continue;
        if (strcasecmp(line, "ReportLevels") == 0) {
            if (!back || psb_report_status())
                fprintf(stderr, "DEBUG: the printer sent no status\n");
        } else {
            fprintf(stderr, "DEBUG: unsupported command ignored\n");
        }
    }
    if (in != stdin) fclose(in);
    return 0;
}
