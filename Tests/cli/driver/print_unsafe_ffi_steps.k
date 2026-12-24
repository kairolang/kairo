// A call whose callee ends in an operator step is at its `(`, as a call of an
// unnamed value is: `make_sum().op+(x)` is two uses at two places

ffi "c++" import "inputs/print_unsafe/values.hh"

fn main() -> i32 {
    var s = make_sum().op+(make_sum())
    var t = s.op+(s).op+(s)
    return s.v + t.v
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --print-unsafe | %FileCheck %s --match-full-lines --implicit-check-not="{{.+}}"
// CHECK: {{.*[/]}}print_unsafe_ffi_steps.k:4:1: ffi: ffi "c++" import "inputs/print_unsafe/values.hh"
// CHECK-NEXT: {{.*[/]}}print_unsafe_ffi_steps.k:7:13: ffi: var s = make_sum().op+(make_sum())
// CHECK-NEXT: {{.*[/]}}print_unsafe_ffi_steps.k:7:27: ffi: var s = make_sum().op+(make_sum())
// CHECK-NEXT: {{.*[/]}}print_unsafe_ffi_steps.k:7:28: ffi: var s = make_sum().op+(make_sum())
// CHECK-NEXT: {{.*[/]}}print_unsafe_ffi_steps.k:8:18: ffi: var t = s.op+(s).op+(s)
// CHECK-NEXT: {{.*[/]}}print_unsafe_ffi_steps.k:8:25: ffi: var t = s.op+(s).op+(s)
// CHECK-NEXT: 6 unsafe uses, 0 unchecked, 0 imports not read on this target
