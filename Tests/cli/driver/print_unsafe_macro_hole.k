// A use in the hole of an f-string a macro body writes is listed where the
// body writes it

fn w(x: i32) -> i32 {
    return x
}

fn w(x: i32) unsafe -> i32 {
    return x + 1
}

macro text!(e) { f"{unsafe w(e)} {unsafe -e}" }

fn main() -> i32 {
    var s = text!(1)
    return s.size() as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --print-unsafe | %FileCheck %s --match-full-lines --implicit-check-not="{{.+}}"
// CHECK: {{.*[/]}}print_unsafe_macro_hole.k:8:14: fn: fn w(x: i32) unsafe -> i32 {
// CHECK-NEXT: {{.*[/]}}print_unsafe_macro_hole.k:12:21: select: macro text!(e) { f"{unsafe w(e)} {unsafe -e}" }
// CHECK-NEXT: {{.*[/]}}print_unsafe_macro_hole.k:12:35: prefix: macro text!(e) { f"{unsafe w(e)} {unsafe -e}" }
// CHECK-NEXT: 3 unsafe uses, 0 unchecked, 0 imports not read on this target
