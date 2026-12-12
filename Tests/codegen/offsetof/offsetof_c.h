#pragma once

// The C twins of type_form_run.k's records, and C's offsetof of each
// field the test asks Kairo for.
struct CWire {
    unsigned char kind;
    unsigned long long len;
    unsigned short crc;
};

struct COuter {
    unsigned char tag;
    struct CWire w;
};

static inline int c_wire_kind(void) { return (int)__builtin_offsetof(struct CWire, kind); }
static inline int c_wire_len(void) { return (int)__builtin_offsetof(struct CWire, len); }
static inline int c_wire_crc(void) { return (int)__builtin_offsetof(struct CWire, crc); }
static inline int c_outer_w_crc(void) { return (int)__builtin_offsetof(struct COuter, w.crc); }
