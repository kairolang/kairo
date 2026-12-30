// A use in a file the input imports is listed with it, in path order. Bare is
// own: the bundled library's uses are left out. all lists them too

import shared

fn main() -> i32 {
    var x = 1
    unsafe {
        x = 2
    }

    return shared::shared(&x)
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s -I %S/inputs/print_unsafe --print-unsafe | %FileCheck %s --match-full-lines --implicit-check-not="{{.+}}"
// RUN: %kairo %s -I %S/inputs/print_unsafe --print-unsafe=own | %FileCheck %s --match-full-lines
// RUN: %kairo %s -I %S/inputs/print_unsafe --print-unsafe=all | %FileCheck %s --check-prefix=ALL
// CHECK: {{.*[/]}}shared.k:2:9: pointer-type: var unsafe *q = unsafe &*p
// CHECK-NEXT: {{.*[/]}}shared.k:2:21: address: var unsafe *q = unsafe &*p
// CHECK-NEXT: {{.*[/]}}shared.k:3:12: expr: return unsafe (*q)
// CHECK-NEXT: {{.*[/]}}print_unsafe_imports.k:8:5: block: unsafe {
// CHECK-NEXT: 4 unsafe uses, 0 unchecked, 0 imports not read on this target
// ALL: {{[/]builtin[/].*}}.k:{{[0-9]+:[0-9]+}}: block: unsafe {
// ALL: {{[/]}}shared.k:2:9: pointer-type: var unsafe *q = unsafe &*p
// ALL: {{[/]}}print_unsafe_imports.k:8:5: block: unsafe {
// ALL: {{^[0-9]+}} unsafe uses, {{[0-9]+}} unchecked, {{[0-9]+}} imports not read on this target
