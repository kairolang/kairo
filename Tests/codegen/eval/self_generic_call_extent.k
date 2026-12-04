// `Self::sz()` and `Self::K` in a computed value inside a generic class name
// the enclosing instance, as `Self` does in a type position: Box<i64>'s
// method has an 8-element array, Box<i16>'s a 2-element one. A `Self` path
// head is not a generic record written without its argument list.

class <T> Box {
    eval K: usize = sizeof(T)

    eval static fn sz() -> usize {
        return sizeof(T)
    }

    fn last(self) -> i32 {
        var a: [i32; Self::sz()]
        var b: [i32; Self::K]
        var i                    = sizeof(T) - 1
        a[i] = 3
        b[i] = 4
        return a[i] + b[i] + sizeof(T) as i32
    }
}

fn main() -> i32 {
    var w = Box<i64>()
    var n = Box<i16>()
    return w.last() + n.last() - 24
    // (3 + 4 + 8) + (3 + 4 + 2) == 24
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe

// REQUIRES: clang
