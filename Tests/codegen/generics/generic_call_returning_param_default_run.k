// A call that returns its own generic parameter has the type it deduces, so
// at overloads of a plain type the candidate that takes that type is the one
// called, as for a typed argument: `id(7)` is an i32, `id(1.5)` an f64, and a
// typed argument beside a literal decides what the literal is.

fn <T> id(x: T) -> T = x
fn <T> second(a: T, b: T) -> T = b

fn kind(x: i32) -> i32 = 1
fn kind(x: i64) -> i32 = 2
fn kind(x: f64) -> i32 = 3
fn kind(x: bool) -> i32 = 4

fn main() -> i32 {
    var big: i64 = 9
    var ok       = kind(id(7)) == 1 && kind(id(1.5)) == 3 && kind(id(true)) == 4
    ok = ok
        && kind(id(big)) == 2
        && kind(second(2, 3)) == 1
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
