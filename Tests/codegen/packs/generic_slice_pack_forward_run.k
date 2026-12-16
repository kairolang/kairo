// A call of a generic `...xs: T` from a generic body: the pack's slice is
// spelled over the caller's own parameter (`Slice<U>`), and each instance of
// the caller makes the real one.

fn <T> count(...xs: T) -> usize {
    return xs.size()
}

fn <T> last_of(...xs: T) -> T {
    return xs[xs.size() - 1]
}

fn <U impl Copyable> twice(const a: U, const b: U) -> usize {
    return count(a, b)
}

fn <U impl Copyable> second_of(const a: U, const b: U) -> U {
    return last_of(a, b)
}

fn main() -> i32 {
    var u: u8 = 4
    if twice(1, 2) != 2 || twice(u, 5) != 2 {
        return 1
    }

    if second_of(1, 2) != 2 || second_of(u, 5) != 5 {
        return 2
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
