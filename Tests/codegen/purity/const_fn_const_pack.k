// A `const` type pack is passed by value (`const T...`), so a const function
// may read it; only a plain pack (references) is a weaker input.

fn add2(a: i32, b: i32) const -> i32 {
    return a + b
}

@no_inline fn <...T> cpy(const ...args: T) const -> i32 {
    return add2(args...)
}

fn main() -> i32 {
    var x: i32 = 1
    var y: i32 = 2
    if cpy(x, y) != 3 {
        return 1
    }

    x = 10
    if cpy(x, y) != 12 {
        return 2
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: SC200E

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe --cache-dir %t.d/o2
// RUN: %t.exe
