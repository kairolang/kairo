// A branch a -D name decides is dropped as text, before the parser: each
// `unsafe` in it is listed as unchecked and its ffi imports as ffi. A module
// it imports is read all the same, so that file's uses are listed too

fn w(x: i32) -> i32 {
    return x
}

fn w(x: i32) unsafe -> i32 {
    return x + 1
}

eval if defined!(KAIRO_TEST_HERE) {
    fn pick() -> i32 {
        return 0
    }
} else {
    ffi "c" import "no_such_header.h"

    import elsewhere

    fn pick() -> i32 {
        return unsafe w(1)
    }
}

fn main() -> i32 {
    return pick()
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s -I %S/inputs/print_unsafe -D KAIRO_TEST_HERE --print-unsafe | %FileCheck %s --match-full-lines --implicit-check-not="{{.+}}"
// CHECK: {{.*[/]}}elsewhere.k:1:20: fn: pub fn elsewhere() unsafe -> i32 {
// CHECK-NEXT: {{.*[/]}}print_unsafe_dropped_text.k:9:14: fn: fn w(x: i32) unsafe -> i32 {
// CHECK-NEXT: {{.*[/]}}print_unsafe_dropped_text.k:18:5: ffi: ffi "c" import "no_such_header.h"
// CHECK-NEXT: {{.*[/]}}print_unsafe_dropped_text.k:23:16: unchecked: return unsafe w(1)
// CHECK-NEXT: 4 unsafe uses, 1 unchecked, {{[0-9]+}} imports not read on this target
