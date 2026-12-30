// The methods of an `atomic T` complete after its `.` and after the `->` of a
// pointer to one, and hover shows the signature and the comment the library
// gives them. A plain value of T has none of them. Driven by
// inputs/atomic_methods.py over a scripted LSP session.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/atomic_methods.py %lsp_dev %kals | %FileCheck %s
// CHECK: settled: yes
// CHECK-NEXT: an atomic: fetch_add load store
// CHECK-NEXT: a pointer to one: fetch_add load store
// CHECK-NEXT: a plain value: none
// CHECK-NEXT: hover signature: yes
// CHECK-NEXT: hover comment: yes
// CHECK-NEXT: clean shutdown: yes
