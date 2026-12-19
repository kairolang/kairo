// A `@fieldwidth(N)` field of a plain enum type holds every variant's value: a
// store would drop the high bits of one that does not fit, and a signed enum's
// top bit reads back as its sign. N against the enum's own word is checked
// after its values pick that word.

enum Eight { A, B, C, D, E, F, G, H }

enum Sparse { Low = 1, High = 300 }

enum Signed derives i8 { Zero = 0, Two = 2 }

enum Negative derives i8 { Minus = -4, One = 1 }

enum Small { P = 1, Q = 2 }

struct Bad {
    @fieldwidth(2) var  eight:  Eight
    @fieldwidth(8) var  sparse: Sparse
    @fieldwidth(2) var  sg:     Signed
    @fieldwidth(2) var  neg:    Negative
    @fieldwidth(20) var wide:   Small
}

struct Good {
    @fieldwidth(3) var eight:  Eight
    @fieldwidth(9) var sparse: Sparse
    @fieldwidth(3) var sg:     Signed
    @fieldwidth(3) var neg:    Negative
    @fieldwidth(2) var small:  Small
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: layout_bitfield_enum_width.k:17:17: error [SC144E]: '@fieldwidth(2)' cannot hold every value of 'Eight': 'E' is 4, which needs 3 bits
// CHECK: layout_bitfield_enum_width.k:18:17: error [SC144E]: '@fieldwidth(8)' cannot hold every value of 'Sparse': 'High' is 300, which needs 9 bits
// CHECK: layout_bitfield_enum_width.k:19:17: error [SC144E]: '@fieldwidth(2)' cannot hold every value of 'Signed': 'Two' is 2, which needs 3 bits
// CHECK: layout_bitfield_enum_width.k:20:17: error [SC144E]: '@fieldwidth(2)' cannot hold every value of 'Negative': 'Minus' is -4, which needs 3 bits
// CHECK: layout_bitfield_enum_width.k:21:17: error [SC144E]: '@fieldwidth' expects one integer literal from 1 to 8, the width of 'Small' in bits
