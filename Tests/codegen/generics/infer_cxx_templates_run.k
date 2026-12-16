// An imported C++ function template and class template called with no argument written:
// a by-value T, const T&, T& (taking a marked mutable variable), T*, T (&)[N], two
// parameters, a class template deduced from its constructor, a reference result handed to
// a Kairo generic (the reference is not part of T), and a template called from inside a
// Kairo generic body with that body's T.

ffi "c++" import "inputs/infer_cxx_templates.h"

fn <T> kairo_sz(x: T) -> usize = sizeof T
fn <T> via_cxx(x: T) -> usize = tp::sz(x)
fn <T> twice_cxx(x: T) -> T = tp::twice(x)

fn main() -> i32 {
    if tp::twice(4) != 8 || tp::twice(1.5) != 3.0 { return 1 }
    var a: i64 = 5
    const c: i64 = 7
    if tp::sz(a) != 8 || tp::sz(1u8) != 1 || tp::two(1i16, 2.5) != 28 { return 2 }
    if tp::szref(a) != 8 || tp::szref(c) != 8 || tp::szref(3) != 4 { return 3 }
    if tp::szmut(&a) != 8 || a != 6 { return 4 }
    unsafe {
        var p: unsafe *i64 = &a as unsafe *i64
        if tp::szptr(p) != 806 { return 5 }
    }
    var arr: [i16; 3] = [1, 2, 3]
    if tp::arrn(&arr) != 302 { return 6 }

    var w = tp::Wrap(5i64)
    if w.s() != 8 { return 7 }
    var p2 = tp::Pair2(1, 2)
    var i: i32 = 5
    if kairo_sz(tp::gref(&i)) != 4 || kairo_sz(tp::cref(i)) != 4 { return 8 }
    if via_cxx(1i16) != 2 || via_cxx(1.5) != 8 || twice_cxx(4i64) != 8 { return 9 }
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
