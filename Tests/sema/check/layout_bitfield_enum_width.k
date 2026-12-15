// A `@bitfield(N)` field of a plain enum type holds every variant's value: a
// store would drop the high bits of one that does not fit, and a signed enum's
// top bit reads back as its sign. N against the enum's own word is checked
// after its values pick that word.

enum Eight { A, B, C, D, E, F, G, H }

enum Sparse { Low = 1, High = 300 }

enum Signed derives i8 { Zero = 0, Two = 2 }

enum Negative derives i8 { Minus = -4, One = 1 }

enum Small { P = 1, Q = 2 }

struct Bad {
    @bitfield(2) var  eight:  Eight
    @bitfield(8) var  sparse: Sparse
    @bitfield(2) var  sg:     Signed
    @bitfield(2) var  neg:    Negative
    @bitfield(20) var wide:   Small
}

struct Good {
    @bitfield(3) var eight:  Eight
    @bitfield(9) var sparse: Sparse
    @bitfield(3) var sg:     Signed
    @bitfield(3) var neg:    Negative
    @bitfield(2) var small:  Small
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: layout_bitfield_enum_width.k:17:15: error [SC144E]: '@bitfield(2)' cannot hold every value of 'Eight': 'E' is 4, which needs 3 bits
// CHECK: layout_bitfield_enum_width.k:18:15: error [SC144E]: '@bitfield(8)' cannot hold every value of 'Sparse': 'High' is 300, which needs 9 bits
// CHECK: layout_bitfield_enum_width.k:19:15: error [SC144E]: '@bitfield(2)' cannot hold every value of 'Signed': 'Two' is 2, which needs 3 bits
// CHECK: layout_bitfield_enum_width.k:20:15: error [SC144E]: '@bitfield(2)' cannot hold every value of 'Negative': 'Minus' is -4, which needs 3 bits
// CHECK: layout_bitfield_enum_width.k:21:15: error [SC144E]: '@bitfield' expects one integer literal from 1 to 8, the width of 'Small' in bits
