// SPDX-License-Identifier: MIT
// Printer status over the CUPS back channel, reported to CUPS as supply state.
#ifndef PSB_STATUS_H
#define PSB_STATUS_H

// Whether CUPS gave us a back channel (file descriptor 3). Call before opening
// any file, which could otherwise end up on that descriptor.
int psb_has_back_channel(void);
// Asks for the status (PJL INFO STATUS, nothing is printed) and writes the
// STATE:/ATTR: messages to stderr. Returns 0 if the printer answered.
int psb_report_status(void);

#endif
