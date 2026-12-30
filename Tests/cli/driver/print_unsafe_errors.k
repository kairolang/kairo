// A program with errors keeps its error exit, and what is known of it is
// printed: every kind syntax decides, and unchecked for the rest when Sema
// never ran. A note on stderr says that the list may be incomplete

fn w(x: i32) -> i32 {
    return x
}

fn w(x: i32) unsafe -> i32 {
    return x + 1
}

fn main() -> i32 {
    var a      = unsafe (w(1))
    var b      = unsafe w(1)
    var c: i32 = "text"
    return a + b
}

// --- lit wiring -----------------------------------------------------------
// RUN: not %kairo %s --print-unsafe > %t.out 2> %t.err
// RUN: %FileCheck %s --input-file=%t.out --match-full-lines --implicit-check-not="{{.+}}"
// RUN: %FileCheck %s --input-file=%t.err --check-prefix=NOTE
// NOTE: error [SC028E]
// NOTE: note [U001N]: the program has errors, so the --print-unsafe list may be incomplete
// RUN: not %kairo %S/inputs/print_unsafe/syntax_error.k --print-unsafe > %t.out 2> %t.err
// RUN: %FileCheck %s --input-file=%t.out --check-prefix=SYNTAX --match-full-lines --implicit-check-not="{{.+}}"
// RUN: %FileCheck %s --input-file=%t.err --check-prefix=PARSE
// PARSE: error [S052E]
// PARSE: note [U001N]: the program has errors, so the --print-unsafe list may be incomplete
// CHECK: {{.*[/]}}print_unsafe_errors.k:9:14: fn: fn w(x: i32) unsafe -> i32 {
// CHECK-NEXT: {{.*[/]}}print_unsafe_errors.k:14:18: expr: var a      = unsafe (w(1))
// CHECK-NEXT: {{.*[/]}}print_unsafe_errors.k:15:18: select: var b      = unsafe w(1)
// CHECK-NEXT: 3 unsafe uses, 0 unchecked, 0 imports not read on this target
// SYNTAX: {{.*[/]}}syntax_error.k:2:14: fn: fn w(x: i32) unsafe -> i32 { return x + 1 }
// SYNTAX-NEXT: {{.*[/]}}syntax_error.k:5:13: expr: var a = unsafe (w(1))
// SYNTAX-NEXT: {{.*[/]}}syntax_error.k:6:13: unchecked: var b = unsafe w(1)
// SYNTAX-NEXT: 3 unsafe uses, 1 unchecked, 0 imports not read on this target
