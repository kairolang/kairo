// The `unsafe` of a nullable raw pointer is a pointer-type use, with the `?`
// outside the parentheses and without any

fn bare(p: unsafe *i32?) -> i32 {
    return 1
}

fn grouped(p: (unsafe *i32)?) -> i32 {
    return 1
}

fn main() -> i32 {
    return bare(null) + grouped(null)
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --print-unsafe | %FileCheck %s --match-full-lines --implicit-check-not="{{.+}}"
// CHECK: {{.*[/]}}print_unsafe_nullable.k:4:12: pointer-type: fn bare(p: unsafe *i32?) -> i32 {
// CHECK-NEXT: {{.*[/]}}print_unsafe_nullable.k:8:16: pointer-type: fn grouped(p: (unsafe *i32)?) -> i32 {
// CHECK-NEXT: 2 unsafe uses, 0 unchecked, 0 imports not read on this target
