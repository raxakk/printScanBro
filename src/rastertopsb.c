// SPDX-License-Identifier: MIT
// CUPS filter: application/vnd.cups-raster -> DCP-7030 print data.
//
// Options arrive in the page header, set by the PPD:
//   cupsMediaType  index into media_names
//   MediaPosition  2 = manual feed
//   cupsInteger0   toner save
//   cupsInteger1   reduce paper curl
//   cupsInteger2   improve toner fixing
//   cupsInteger3   halftoning (psb_ht_mode)
// Copies are made by CUPS (cupsManualCopies), so they come out collated.
#include <cups/cups.h>
#include <cups/raster.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "encode.h"
#include "halftone.h"
#include "status.h"

static volatile sig_atomic_t cancelled;

static void on_term(int sig) {
    (void)sig;
    cancelled = 1;
}

static const char *const media_names[] = {
    "REGULAR", "THIN", "THICK", "THICK2", "THICK2" /* bond */,
    "TRANSPARENCY", "ENVELOPES", "ENVTHICK", "ENVTHIN", "RECYCLED",
};

// Paper sizes known to the printer, in points.
static const struct { const char *name; int w, h; } papers[] = {
    {"A4", 595, 842},     {"LETTER", 612, 792},  {"LEGAL", 612, 1008},
    {"EXECUTIVE", 522, 756}, {"A5", 420, 595},   {"A6", 297, 420},
    {"B5", 499, 709},     {"JISB5", 516, 729},   {"DL", 312, 624},
    {"C5", 459, 649},     {"COM10", 297, 684},   {"MONARCH", 279, 540},
    {"DLL", 624, 312},    {"A4LONG", 595, 1148}, {"POSTCARD", 284, 419},
};

// Exact match if there is one, otherwise the smallest size that holds the page.
// A page that fits no size (custom sizes wider than A4 and longer than Legal)
// gets the size it overhangs least.
// *fits is set to 0 in the last case.
static const char *paper_for(int w, int h, int *fits) {
    *fits = 1;
    const char *best = NULL, *closest = "A4";
    long best_area = -1, least_overhang = -1;
    for (size_t i = 0; i < sizeof papers / sizeof papers[0]; i++) {
        if (abs(papers[i].w - w) <= 2 && abs(papers[i].h - h) <= 2) return papers[i].name;
        long area = (long)papers[i].w * papers[i].h;
        if (papers[i].w >= w && papers[i].h >= h && (best_area < 0 || area < best_area)) {
            best = papers[i].name;
            best_area = area;
        }
        long overhang = (w > papers[i].w ? w - papers[i].w : 0) + (h > papers[i].h ? h - papers[i].h : 0);
        if (least_overhang < 0 || overhang < least_overhang) {
            closest = papers[i].name;
            least_overhang = overhang;
        }
    }
    if (best) return best;
    *fits = 0;
    return closest;
}

static const char *paper_name(const cups_page_header2_t *h) {
    int fits;
    return paper_for((int)h->PageSize[0], (int)h->PageSize[1], &fits);
}

static const char *on_off(unsigned v) { return v ? "ON" : "OFF"; }

static void job_begin(const cups_page_header2_t *h, const char *title) {
    unsigned media = h->cupsMediaType;
    if (media >= sizeof media_names / sizeof media_names[0]) media = 0;

    printf("\033%%-12345X@PJL\n@PJL SET HOLD=OFF\n@PJL JOB NAME=\"%s\"\n", title);
    if (h->HWResolution[0] >= 1200)
        printf("@PJL SET RAS1200MODE = TRUE\n");
    else
        printf("@PJL SET RAS1200MODE = OFF\n@PJL SET RESOLUTION = %u\n", h->HWResolution[0]);
    printf("@PJL SET ECONOMODE = %s\n", on_off(h->cupsInteger[0]));
    printf("@PJL SET LESSPAPERCURL=%s\n", on_off(h->cupsInteger[1]));
    printf("@PJL SET FIXINTENSITYUP=%s\n", on_off(h->cupsInteger[2]));
    printf("@PJL SET MEDIATYPE=%s\n", media_names[media]);
    printf("@PJL SET ORIENTATION = PORTRAIT\n");
    int fits;
    const char *paper = paper_for((int)h->PageSize[0], (int)h->PageSize[1], &fits);
    if (!fits)
        fprintf(stderr, "WARNING: No paper size of the printer holds %ux%u pt, using %s\n",
                h->PageSize[0], h->PageSize[1], paper);
    printf("@PJL SET PAPER = %s\n", paper);
    printf("@PJL SET PAGEPROTECT = AUTO\n@PJL ENTER LANGUAGE = PCL\n\033E");
    fputs(h->MediaPosition == 2 ? "\033&l2H" : "\033&l1h1001H", stdout);
}

static void job_end(const char *title) {
    printf("\033%%-12345X@PJL\n@PJL EOJ NAME=\"%s\"\n\033%%-12345X", title);
}

// The job name goes into a quoted PJL string: plain ASCII only.
static void clean_title(char *out, size_t size, const char *in) {
    size_t n = 0;
    for (; *in && n + 1 < size; in++)
        if (*in >= 0x20 && *in < 0x7F && *in != '"') out[n++] = *in;
    out[n] = '\0';
    if (!n) snprintf(out, size, "printScanBro");
}

// The printer takes these settings once per job (PJL), from the first page.
static int same_job_settings(const cups_page_header2_t *a, const cups_page_header2_t *b) {
    return a->HWResolution[0] == b->HWResolution[0] &&
           paper_name(a) == paper_name(b) &&
           a->cupsMediaType == b->cupsMediaType && a->MediaPosition == b->MediaPosition &&
           !memcmp(a->cupsInteger, b->cupsInteger, 3 * sizeof a->cupsInteger[0]);
}

// Left margin of the page in bytes, as the printer expects it.
static size_t indent_for(unsigned dpi) { return dpi >= 1200 ? 18 : dpi >= 600 ? 9 : 4; }

static int print_page(cups_raster_t *ras, const cups_page_header2_t *h) {
    unsigned dpi = h->HWResolution[0];
    if ((dpi != 300 && dpi != 600 && dpi != 1200) || h->HWResolution[1] != dpi) {
        fprintf(stderr, "ERROR: Unsupported resolution\n");
        return -1;
    }
    int gray = h->cupsColorSpace == CUPS_CSPACE_W || h->cupsColorSpace == CUPS_CSPACE_SW;
    if (h->cupsBitsPerPixel != 8 || (!gray && h->cupsColorSpace != CUPS_CSPACE_K)) {
        fprintf(stderr, "ERROR: Unsupported raster format\n");
        return -1;
    }
    size_t indent = indent_for(dpi);
    unsigned width = h->cupsWidth;
    // Line length in bytes, rounded up to an even number.
    size_t image = (((size_t)width + 7) / 8 + 1) & ~(size_t)1;
    if (!width || width > h->cupsBytesPerLine || indent + image > PSB_MAX_ROW) {
        fprintf(stderr, "ERROR: Page is too wide\n");
        return -1;
    }

    uint8_t *in = malloc(h->cupsBytesPerLine);
    static psb_encoder enc;
    psb_halftone ht;
    psb_ht_mode mode = h->cupsInteger[3] == PSB_HT_DIFFUSION ? PSB_HT_DIFFUSION : PSB_HT_CLUSTERED;
    if (!in || psb_halftone_init(&ht, mode, width, dpi)) {
        fprintf(stderr, "ERROR: Out of memory\n");
        free(in);
        return -1;
    }

    // One copy: CUPS sends every copy itself (cupsManualCopies in the PPD), so
    // NumCopies would multiply them.
    fputs("\033&l1X", stdout);
    psb_page_begin(&enc, stdout, indent + image);
    int result = 0;
    uint8_t row[PSB_MAX_ROW];
    for (unsigned y = 0; y < h->cupsHeight && !cancelled; y++) {
        if (cupsRasterReadPixels(ras, in, h->cupsBytesPerLine) != h->cupsBytesPerLine) {
            fprintf(stderr, "ERROR: Raster data ends early\n");
            result = -1;
            break;
        }
        if (gray)
            for (unsigned x = 0; x < width; x++) in[x] = (uint8_t)(255 - in[x]);
        memset(row, 0, indent + image);
        psb_halftone_line(&ht, y, in, row + indent);
        psb_page_line(&enc, row);
    }
    psb_page_end(&enc); // also on error, so the printer leaves raster mode
    psb_halftone_free(&ht);
    free(in);
    return result;
}

int main(int argc, char **argv) {
    if (argc != 6 && argc != 7) {
        fprintf(stderr, "Usage: %s job user title copies options [file]\n", argv[0]);
        return 1;
    }
    int back = psb_has_back_channel();
    int fd = 0;
    if (argc == 7 && (fd = open(argv[6], O_RDONLY)) < 0) {
        perror("ERROR: Unable to open raster file");
        return 1;
    }
    signal(SIGPIPE, SIG_IGN);
    struct sigaction sa = {.sa_handler = on_term};
    sigaction(SIGTERM, &sa, NULL);

    cups_raster_t *ras = cupsRasterOpen(fd, CUPS_RASTER_READ);
    if (!ras) {
        fprintf(stderr, "ERROR: Unable to read raster data\n");
        return 1;
    }
    char title[64];
    clean_title(title, sizeof title, argv[3]);

    cups_page_header2_t header, first;
    unsigned pages = 0;
    int failed = 0;
    while (!cancelled && !failed && cupsRasterReadHeader2(ras, &header)) {
        if (!pages) {
            if (back) psb_report_status(); // toner warnings, before the job
            job_begin(&header, title);
            first = header;
        } else if (!same_job_settings(&first, &header)) {
            if (header.HWResolution[0] != first.HWResolution[0]) {
                fprintf(stderr, "ERROR: All pages of a job need the same resolution\n");
                failed = 1;
                break;
            }
            fprintf(stderr, "WARNING: Page %u differs from page 1 in paper size, media or options; "
                            "the printer uses those of page 1\n", pages + 1);
        }
        pages++;
        fprintf(stderr, "PAGE: %u 1\n", pages);
        failed = print_page(ras, &header) != 0;
    }
    if (pages) job_end(title);
    cupsRasterClose(ras);
    if (fd) close(fd);

    if (!pages && !cancelled) {
        fprintf(stderr, "ERROR: No pages to print\n");
        return 1;
    }
    return failed || fflush(stdout) ? 1 : 0;
}
