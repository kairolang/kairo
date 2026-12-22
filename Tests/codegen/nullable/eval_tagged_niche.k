// A nullable over a tagged nullable or enum keeps null as a spare tag value,
// and builds and tests it at compile time: the constructor that writes the
// value and the test that reads it are constexpr. The exit status is the
// number of the first failing case.

enum Shape { Dot { n: i64 }, Line }

eval fn twice() -> i32 {
    var none: (i32?)? = null
    var inner: i32? = null
    var some: (i32?)? = inner
    if none != null {
        return 1
    }

    if some == null || none == some {
        return 2
    }

    return 0
}

eval fn tagged() -> i32 {
    var none: Shape? = null
    var line: Shape? = Shape::Line
    if none != null {
        return 3
    }

    if line == null {
        return 4
    }

    return 0
}

eval TWICE:  i32 = twice()
eval TAGGED: i32 = tagged()

fn main() -> i32 {
    if TWICE != 0 {
        return TWICE
    }

    return TAGGED
}

// --- lit wiring -----------------------------------------------------------
// The nested nullables are S055W ("rarely what you want"): wanted here.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
