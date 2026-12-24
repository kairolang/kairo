// A use a macro body writes is listed where it is written, once, however often
// the macro expands. A use in a macro's argument is the argument's

ffi "c" import "stdlib.h"

fn w(x: i32) -> i32 {
    return x
}

fn w(x: i32) unsafe -> i32 {
    return x + 1
}

fn plain(x: i32) -> i32 {
    return x
}

macro same!(e) { e }
macro pick!(e) { unsafe w(e) }
macro outer!(e) { pick!(e) }
macro size!(e) { abs(e) }
macro block!(p) { unsafe { p = 5 } }
macro raw!() { unsafe *i32 }

fn main() -> i32 {
    var a = same!(w(1))
    var b = outer!(2)
    var c = pick!(3)
    var d = pick!(4)
    var e = same!(unsafe plain(4))
    block!(a)
    var q: raw!() = unsafe &a
    return size!(a) + size!(b + c + d + e)
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --print-unsafe | %FileCheck %s --match-full-lines --implicit-check-not="{{.+}}"
// RUN: env KAIRO_AST_ROUNDTRIP=1 %kairo %s --print-unsafe | %FileCheck %s --match-full-lines --implicit-check-not="{{.+}}"
// CHECK: {{.*[/]}}print_unsafe_macro.k:4:1: ffi: ffi "c" import "stdlib.h"
// CHECK-NEXT: {{.*[/]}}print_unsafe_macro.k:10:14: fn: fn w(x: i32) unsafe -> i32 {
// CHECK-NEXT: {{.*[/]}}print_unsafe_macro.k:19:18: select: macro pick!(e) { unsafe w(e) }
// CHECK-NEXT: {{.*[/]}}print_unsafe_macro.k:21:18: ffi: macro size!(e) { abs(e) }
// CHECK-NEXT: {{.*[/]}}print_unsafe_macro.k:22:19: block: macro block!(p) { unsafe { p = 5 } }
// CHECK-NEXT: {{.*[/]}}print_unsafe_macro.k:23:16: pointer-type: macro raw!() { unsafe *i32 }
// CHECK-NEXT: {{.*[/]}}print_unsafe_macro.k:30:19: prefix: var e = same!(unsafe plain(4))
// CHECK-NEXT: {{.*[/]}}print_unsafe_macro.k:32:21: address: var q: raw!() = unsafe &a
// CHECK-NEXT: 8 unsafe uses, 0 unchecked, 0 imports not read on this target
