// The body of an `eval for` is checked, so its calls are settled

ffi "c" import "stdlib.h"

fn w(x: i32) -> i32 {
    return x
}

fn w(x: i32) unsafe -> i32 {
    return x + 1
}

fn main() -> i32 {
    var t = 0
    eval for i in 0..3 {
        t += unsafe w(i)
        t += abs(i)
    }

    return t
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --print-unsafe | %FileCheck %s --match-full-lines --implicit-check-not="{{.+}}"
// CHECK: {{.*[/]}}print_unsafe_eval_for.k:3:1: ffi: ffi "c" import "stdlib.h"
// CHECK-NEXT: {{.*[/]}}print_unsafe_eval_for.k:9:14: fn: fn w(x: i32) unsafe -> i32 {
// CHECK-NEXT: {{.*[/]}}print_unsafe_eval_for.k:16:14: select: t += unsafe w(i)
// CHECK-NEXT: {{.*[/]}}print_unsafe_eval_for.k:17:14: ffi: t += abs(i)
// CHECK-NEXT: 4 unsafe uses, 0 unchecked, 0 imports not read on this target
