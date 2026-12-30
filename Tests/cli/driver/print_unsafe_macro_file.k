// A macro's `unsafe` is settled by an expansion in any file. One that no file
// expands stays unchecked

import macros::negated!

fn main() -> i32 {
    return negated!(0)
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s -I %S/inputs/print_unsafe --print-unsafe | %FileCheck %s --match-full-lines --implicit-check-not="{{.+}}"
// CHECK: {{.*[/]}}macros.k:1:25: prefix: pub macro negated!(e) { unsafe -e }
// CHECK-NEXT: {{.*[/]}}macros.k:2:19: unchecked: macro never!(e) { unsafe (e) }
// CHECK-NEXT: 2 unsafe uses, 1 unchecked, 0 imports not read on this target
