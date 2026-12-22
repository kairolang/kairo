// A backend warning for a statement of a closure body names that statement's
// line, also where the source ahead of the body is shorter than what the
// compiler writes in front of it.

ffi "c" import "keeps_warning.h"

fn apply(f: fn() -> void) {
    f()
}

fn main() -> i32 {
    var k = 2
    var w = fn () -> i32 {
        c_warns(1)
        return 1
    }

    apply(fn () { c_warns(2) })
    var one = w()
    apply(fn () { c_warns(k) })
    apply(
        fn () {
            c_warns(3)
        },
    )

    return one - 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/inputs/dropped_call -o %t.exe > %t.log 2>&1 || { cat %t.log; false; }
// RUN: %FileCheck %s --implicit-check-not="warning [" < %t.log
// RUN: %t.exe
// CHECK: closure_warning_line.k:14:{{[0-9]+}}: warning [C1117W]
// CHECK: closure_warning_line.k:18:{{[0-9]+}}: warning [C1117W]
// CHECK: closure_warning_line.k:20:{{[0-9]+}}: warning [C1117W]
// CHECK: closure_warning_line.k:23:{{[0-9]+}}: warning [C1117W]
