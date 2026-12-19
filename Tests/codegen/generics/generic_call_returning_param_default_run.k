// A call that returns its own generic parameter has the type it deduces:
// `id(7)` is an i32, `id(1.5)` an f64, and a typed argument beside a literal
// decides what the literal is. Read through a variable, that type picks the
// overload as a typed argument does; written straight into an overload set,
// an integer literal competes among the integer candidates (see
// generic_literal_kind_overload_run.k).

fn <T> id(x: T) -> T = x
fn <T> second(a: T, b: T) -> T = b

fn kind(x: i32) -> i32 = 1
fn kind(x: i64) -> i32 = 2
fn kind(x: f64) -> i32 = 3
fn kind(x: bool) -> i32 = 4

fn main() -> i32 {
    var big: i64 = 9
    var i7       = id(7)
    var s23      = second(2, 3)
    var ok       = kind(i7) == 1 && kind(id(1.5)) == 3 && kind(id(true)) == 4
    ok = ok
        && kind(id(big)) == 2
        && kind(s23) == 1
        && kind(second(big, 3)) == 2
        && kind(second(3, big)) == 2
        && kind(id<i64>(7)) == 2
    return if (ok) => (0) else => 1
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
