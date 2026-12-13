// Zero-sized types: the distance of two pointers to one, the addresses of two
// zero-sized variables compared, a zero-sized value across an exported
// signature (zst_ffi_c.k has the ffi "c" side), and a
// constant index into an array of zero-sized elements.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not=SC404E --implicit-check-not=SC405W --implicit-check-not=SC369E

struct Marker { }
struct Two { var a: Marker; var b: Marker }
struct Sized { var x: u8 }

fn dist(p: unsafe *Marker, q: unsafe *Marker) -> isize {
    // CHECK: zst_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [SC404E]: a pointer difference counts pointees, and 'unsafe *Marker' points to a zero-sized type
    return p - q
}

fn dist_empty_array(p: unsafe *[u64; 0], q: unsafe *[u64; 0]) -> isize {
    // CHECK: zst_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [SC404E]:
    return p - q
}

// A sized pointee keeps its distance; moving a zero-sized pointer stays legal.
fn dist_sized(p: unsafe *Sized, q: unsafe *Sized) -> isize {
    return p - q
}

fn step(p: unsafe *Marker, n: usize) -> unsafe *Marker {
    return p + n
}

fn addr() -> bool {
    var a: Marker
    var b: Marker
    // CHECK: zst_errors.k:[[@LINE+1]]:{{[0-9]+}}: warning [SC405W]: '&a == &b' may or may not be true and is unspecified: 'a' and 'b' are zero-sized, so they may share an address
    return &a == &b
}

fn addr_ne() -> bool {
    var a: Two
    var b: Two
    // CHECK: zst_errors.k:[[@LINE+1]]:{{[0-9]+}}: warning [SC405W]: '&a != &b' may or may not be true
    return &a != &b
}

// One object, or a sized type: the answer is known, so no warning.
fn addr_same() -> bool {
    var a: Marker
    return &a == &a
}

fn addr_sized() -> bool {
    var a: Sized
    var b: Sized
    return &a == &b
}

// CHECK: zst_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [SC369E]: parameter 'm' of 'export_marker' has type 'Marker', which is zero-sized, and C has no zero-sized type both sides agree on
@export("zst_export") fn export_marker(m: Marker) -> i32 {
    return 0
}

// A constant index out of range of an array of zero-sized elements, and any
// index into [T; 0], is refused as for any fixed array.
fn index_const() {
    var a: [Marker; 4]
    // CHECK: zst_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [SC291E]:
    var m = a[4]
    var e: [u64; 0]
    // CHECK: zst_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [SC291E]:
    var x = e[0]
}
