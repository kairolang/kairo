// An untyped literal at a parameter another argument deduces takes the type
// that argument bound, on either side of it: `second(u, 2)` and
// `second(2, u)` with a `usize` are both T = usize, as a literal takes a
// concrete parameter's type. A nullable parameter binds T the same way, and
// `null` takes the nullable of what was bound. With no typed argument the
// literal's own default decides (`second(2, 3)` is T = i32).

fn <T> second(a: T, b: T) -> T {
    return b
}

fn <T> or_else(a: T?, b: T) -> T {
    return a ?? b
}

fn <T> pick(a: T, b: T?) -> T {
    return b ?? a
}

fn kind(x: usize) -> i32 = 1
fn kind(x: i32) -> i32 = 2
fn kind(x: u8) -> i32 = 3
fn kind(x: f32) -> i32 = 4
fn kind(x: u16) -> i32 = 5

fn main() -> i32 {
    var u: usize = 7
    if kind(second(u, 2)) != 1 || second(u, 2) != 2 { // literal after
        return 1
    }

    if kind(second(2, u)) != 1 || second(5, u) != 7 { // literal before
        return 2
    }

    var b: u8 = 9
    if kind(second(b, 255)) != 3 {
        return 3
    }

    var f: f32 = 1.5
    if kind(second(f, 2)) != 4 || kind(second(0.25, f)) != 4 {
        return 4
    }

    var n: u16? = null
    if kind(or_else(n, 0)) != 5 || or_else(n, 6) != 6 { // T from `u16?`
        return 5
    }

    if kind(pick(u, null)) != 1 || pick(u, null) != 7 { // `null` at `T?`
        return 6
    }

    var s = second(2, 3) // no typed argument
    if kind(s) != 2 {
        return 7
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
