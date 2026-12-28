// The fields of a union share their bytes: a number written to one replaces the
// address another holds, so an address of a local written over that way does not
// outlive the local. A number beside the union replaces nothing.

union Word {
    var p: *const i32
    var n: usize
    var b: [u8; 8]
}

struct Outer {
    var w: Word
    var n: usize
}

fn ok_written_over(@inout w: Word) {
    var x: i32 = 1
    unsafe {
        w.p = const &x
        w.n = 0
    }
}

fn ok_element(@inout w: Word) {
    var x: i32 = 1
    unsafe {
        w.p    = const &x
        w.b[0] = 0
    }
}

fn ok_nested(@inout o: Outer) {
    var x: i32 = 1
    unsafe {
        o.w.p = const &x
        o.w.n += 1
    }
}

fn ok_local() -> usize {
    var w = Word { n: 1 }
    {
        var x: i32 = 1
        unsafe {
            w.p = const &x
            w.n = 2
        }
    }

    unsafe {
        return w.n
    }
}

fn number_beside(@inout o: Outer) {
    var x: i32 = 1
    unsafe {
        o.w.p = const &x
    }

    o.n = 2
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: address_overwritten_in_union.k:58:17: error [SC484E]: a pointer that borrows 'x' is stored through the parameter 'o', which outlives 'x', but 'x' is destroyed at the end of its block
