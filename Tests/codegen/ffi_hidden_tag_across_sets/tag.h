/* The tag alone, as <sys/signal.h> declares `struct sigaction`. */
#pragma once
struct hid { int a; };
static inline struct hid make_hid(int a) { struct hid h = { a }; return h; }
