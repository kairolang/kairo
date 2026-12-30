// ffi is an ffi import, and a call written to what one brings in: a function,
// a method, a constructor. So is a call of a bodiless ffi declaration. A
// function defined here under ffi "c" is Kairo code, a clang builtin comes from
// no import, and an implicit call is written nowhere

ffi "c++" import "inputs/print_unsafe/counter.hh"

ffi "c" fn abs(x: i32) -> i32

ffi "c" fn here(x: i32) -> i32 {
    return x
}

fn main() -> i32 {
    var a = tick(1)
    var c = Counter(2)
    var g = c.get()
    var d = abs(a)
    var e = here(a)
    var f = __builtin_popcount(3 as u32) as i32
    return a + g + d + e + f
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --print-unsafe | %FileCheck %s --match-full-lines --implicit-check-not="{{.+}}"
// CHECK: {{.*[/]}}print_unsafe_ffi.k:6:1: ffi: ffi "c++" import "inputs/print_unsafe/counter.hh"
// CHECK-NEXT: {{.*[/]}}print_unsafe_ffi.k:15:13: ffi: var a = tick(1)
// CHECK-NEXT: {{.*[/]}}print_unsafe_ffi.k:16:13: ffi: var c = Counter(2)
// CHECK-NEXT: {{.*[/]}}print_unsafe_ffi.k:17:15: ffi: var g = c.get()
// CHECK-NEXT: {{.*[/]}}print_unsafe_ffi.k:18:13: ffi: var d = abs(a)
// CHECK-NEXT: 5 unsafe uses, 0 unchecked, 0 imports not read on this target
