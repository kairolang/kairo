// `...xs: T` with T a plain generic parameter (no type pack) is a run of
// arguments of one type: each element deduces T as a lone `x: T` does, the
// body sees a `[T;]`, and an untyped literal takes the type a typed argument
// bound (`count(1, u)` with a `u8` is T = u8), or its default alone.

fn <T> count(...xs: T) -> usize {
    return xs.size()
}

fn <T> last_of(...xs: T) -> T {
    return xs[xs.size() - 1]
}

fn <T> first_or(d: T, ...xs: T) -> T {
    if xs.size() == 0 {
        return d
    }

    return xs[0]
}

fn kind(x: i32) -> i32 = 1
fn kind(x: u8) -> i32 = 2
fn kind(x: f64) -> i32 = 3

fn main() -> i32 {
    if count(1, 2) != 2 {
        return 1
    }

    if count(1, 2, 3, 4) != 4 {
        return 2
    }

    var u: u8 = 9
    if count(1, u, 3) != 3 {
        return 3
    }

    if kind(last_of(1, u)) != 2 || last_of(1, u) != 9 { // literal before
        return 4
    }

    if kind(last_of(u, 2)) != 2 || last_of(u, 2) != 2 { // literal after
        return 5
    }

    var l = last_of(1, 2) // no typed argument: i32
    if kind(l) != 1 {
        return 6
    }

    if first_or(7) != 7 || first_or(7, 5) != 5 { // empty pack
        return 7
    }

    if kind(first_or(u, 3)) != 2 || first_or(u, 3) != 3 {
        return 8
    }

    var f: f64 = 0.5
    if kind(last_of(f, 2.5)) != 3 || last_of(2.5, f) != 0.5 {
        return 9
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
