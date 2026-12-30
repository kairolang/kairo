// Parentheses after `unsafe` cover the operand in a macro body as anywhere
// else: the use is an `expr`, and it picks no unsafe overload

fn w(x: i32) -> i32 {
    return x
}

fn w(x: i32) unsafe -> i32 {
    return x + 1
}

macro group!(e) { unsafe (e) }
macro text!(e) { f"{unsafe (w(e))}" }

fn main() -> i32 {
    var a = group!(w(1))
    var s = text!(2)
    return a + (s.size() as i32)
}

// --- lit wiring -----------------------------------------------------------
// XFAIL: *
// Waits on the parser: inside an expansion it does not see that the operand of
// `unsafe` is parenthesized. When it XPASSes, delete the XFAIL
// RUN: %kairo %s --print-unsafe | %FileCheck %s --match-full-lines --implicit-check-not="{{.+}}"
// CHECK: {{.*[/]}}print_unsafe_macro_grouped.k:8:14: fn: fn w(x: i32) unsafe -> i32 {
// CHECK-NEXT: {{.*[/]}}print_unsafe_macro_grouped.k:12:19: expr: macro group!(e) { unsafe (e) }
// CHECK-NEXT: {{.*[/]}}print_unsafe_macro_grouped.k:13:21: expr: macro text!(e) { f"{unsafe (w(e))}" }
// CHECK-NEXT: 3 unsafe uses, 0 unchecked, 0 imports not read on this target
