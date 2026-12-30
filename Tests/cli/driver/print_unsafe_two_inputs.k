// Two inputs that import one file: its uses are listed once, and the list is
// one list, in path order

import shared

fn main() -> i32 {
    var x = 1
    unsafe {
        x = 3
    }

    return shared::shared(&x)
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s %S/inputs/print_unsafe/second.k -I %S/inputs/print_unsafe --print-unsafe | %FileCheck %s --match-full-lines --implicit-check-not="{{.+}}"
// CHECK: {{.*[/]}}second.k:5:5: block: unsafe {
// CHECK-NEXT: {{.*[/]}}shared.k:2:9: pointer-type: var unsafe *q = unsafe &*p
// CHECK-NEXT: {{.*[/]}}shared.k:2:21: address: var unsafe *q = unsafe &*p
// CHECK-NEXT: {{.*[/]}}shared.k:3:12: expr: return unsafe (*q)
// CHECK-NEXT: {{.*[/]}}print_unsafe_two_inputs.k:8:5: block: unsafe {
// CHECK-NEXT: 5 unsafe uses, 0 unchecked, 0 imports not read on this target
