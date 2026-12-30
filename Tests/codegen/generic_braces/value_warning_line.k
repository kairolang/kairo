// A backend warning in a value of generic braces names that value's line, also
// where the source ahead of the values is shorter than what the compiler writes
// in front of them.

ffi "c" import "keeps_warning.h"

struct <T> P { var a: i32 = 0; var b: i32 = 0 }
struct <T> P<*T> {
    var a: i32 = 0
    var b: i32 = 0
    fn P(self, n: i32) { }
}

fn <T> make(t: T, n: i32) -> i32 {
    var p = P<T> {
        a: ({ var twice = n * 2; c_warns(1); twice - n }),
        b: ({ var half = n / 2; c_warns(2); half }),
    }

    return p.a * 10 + p.b
}

fn main() -> i32 {
    var x: i32 = 5
    return make(1, 2) - make(&x, 2)
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/../inputs/dropped_call -o %t.exe > %t.log 2>&1 || { cat %t.log; false; }
// RUN: %FileCheck %s --implicit-check-not="warning [" < %t.log
// RUN: %t.exe
// CHECK: value_warning_line.k:16:{{[0-9]+}}: warning [C1117W]
// CHECK: value_warning_line.k:17:{{[0-9]+}}: warning [C1117W]
