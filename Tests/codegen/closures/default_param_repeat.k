// Each call that omits a trailing argument of a closure literal gets its own
// copy of the literal default; the default in the parameter list stays
// intact, so a second call that omits it gets the same value. Covers every
// literal kind a closure default may be: integer, float, bool, char, null and
// a plain string.

import std::io::println

fn main() -> i32 {
    var g = fn (a: i32, b: i32 = 4, f: f64 = 1.5, ok: bool = true, c: char = 'z', p: *i32? = &null, s: string = "xy") -> i32 {
        var r = a + b + (s.length() as i32)
        if f > 1.0 {
            r += 100
        }

        if ok {
            r += 1000
        }

        if c == 'z' {
            r += 10000
        }

        if p == &null {
            r += 100000
        }

        return r
    }

    var first  = g(1)
    var second = g(1)
    var given  = g(1, 10, 0.5, false, 'q', &null, "abc")
    var third  = g(2)
    println(f"first {first}")
    println(f"second {second}")
    println(f"given {given}")
    println(f"third {third}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error [

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: first 111107
// OUT-NEXT: second 111107
// OUT-NEXT: given 100014
// OUT-NEXT: third 111108
