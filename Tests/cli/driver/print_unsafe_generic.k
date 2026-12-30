// A generic body is listed once, as written, whatever it is instantiated with,
// and so is an uninstantiated one

fn w(x: i32) -> i32 {
    return x
}

fn w(x: i32) unsafe -> i32 {
    return x + 1
}

fn <T impl Copyable> twice(x: T) -> T {
    var a = unsafe w(1)
    unsafe {
        a = 2
    }

    return x
}

fn <T impl Copyable> never(x: *T) -> unsafe *T {
    return unsafe &*x
}

fn main() -> i32 {
    twice<i64>(1)
    return twice<i32>(0)
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --print-unsafe | %FileCheck %s --match-full-lines --implicit-check-not="{{.+}}"
// CHECK: {{.*[/]}}print_unsafe_generic.k:8:14: fn: fn w(x: i32) unsafe -> i32 {
// CHECK-NEXT: {{.*[/]}}print_unsafe_generic.k:13:13: select: var a = unsafe w(1)
// CHECK-NEXT: {{.*[/]}}print_unsafe_generic.k:14:5: block: unsafe {
// CHECK-NEXT: {{.*[/]}}print_unsafe_generic.k:21:38: pointer-type: fn <T impl Copyable> never(x: *T) -> unsafe *T {
// CHECK-NEXT: {{.*[/]}}print_unsafe_generic.k:22:12: address: return unsafe &*x
// CHECK-NEXT: 5 unsafe uses, 0 unchecked, 0 imports not read on this target
