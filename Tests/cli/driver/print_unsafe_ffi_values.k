// Each call of a chain is a use of its own: `make()(2)` calls `make` and what
// it gives, whose call is at its `(`. An operator of an imported type and a
// call through a function value name no import, so they have no line

ffi "c++" import "inputs/print_unsafe/values.hh"

fn main() -> i32 {
    var f = plain
    var a = f(1)
    var g = Sum()
    var h = g + g
    var k = h[1]
    var m = make()(2)
    return a + k + m
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --print-unsafe | %FileCheck %s --match-full-lines --implicit-check-not="{{.+}}"
// CHECK: {{.*[/]}}print_unsafe_ffi_values.k:5:1: ffi: ffi "c++" import "inputs/print_unsafe/values.hh"
// CHECK-NEXT: {{.*[/]}}print_unsafe_ffi_values.k:10:13: ffi: var g = Sum()
// CHECK-NEXT: {{.*[/]}}print_unsafe_ffi_values.k:13:13: ffi: var m = make()(2)
// CHECK-NEXT: {{.*[/]}}print_unsafe_ffi_values.k:13:19: ffi: var m = make()(2)
// CHECK-NEXT: 4 unsafe uses, 0 unchecked, 0 imports not read on this target
