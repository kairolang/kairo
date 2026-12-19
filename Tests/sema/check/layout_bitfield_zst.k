// A @fieldwidth is refused in a record that also holds a zero-sized field: the
// zero-sized field moves Kairo's offset but not the backend's, and C++ takes
// no alignment attribute on a bit-field to line the two up (SC477E).

struct Empty { }

struct Mixed {
    var e: Empty
    @fieldwidth(3) var a: u32
}

struct Plain {
    @fieldwidth(3) var a: u32
    @fieldwidth(5) var b: u32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: layout_bitfield_zst.k:9:5: error [SC477E]: '@fieldwidth' is not supported on a field of a record with a zero-sized field ('e')
