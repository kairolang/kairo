// A malformed or misplaced line directive is an error.
fn f(x: i32) -> i32 { return x }

@line(0)
@line(-4)
@line(2147483648)
@line("7")
@line
@line()
@line(1, 2)
@file(7)
@file("")
@file(f"a{1}")
@file("a", "b")
fn main() -> i32 {
    f(1); @line(5)
    var a = f(
        @line(5)
        2)
    var b = @line(5) 3
    @line(5) return a
}

@line(5) fn g() { }

macro marked!() {
    @file("gen.in")
    var q = 1
}

fn h() {
    marked!()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="unknown attribute"
// CHECK-DAG: line_mark_errors.k:4:1: error [SC144E]: '@line' takes one line number, an integer literal from 1 to 2147483647
// CHECK-DAG: line_mark_errors.k:5:1: error [SC144E]: '@line' takes one line number
// CHECK-DAG: line_mark_errors.k:6:1: error [SC144E]: '@line' takes one line number
// CHECK-DAG: line_mark_errors.k:7:1: error [SC144E]: '@line' takes one line number
// CHECK-DAG: line_mark_errors.k:8:1: error [SC144E]: '@line' takes one line number
// CHECK-DAG: line_mark_errors.k:9:1: error [SC144E]: '@line' takes one line number
// CHECK-DAG: line_mark_errors.k:10:1: error [SC144E]: '@line' takes one line number
// CHECK-DAG: line_mark_errors.k:11:1: error [SC144E]: '@file' takes one path, a plain string literal that is not empty
// CHECK-DAG: line_mark_errors.k:12:1: error [SC144E]: '@file' takes one path
// CHECK-DAG: line_mark_errors.k:13:1: error [SC144E]: '@file' takes one path
// CHECK-DAG: line_mark_errors.k:14:1: error [SC144E]: '@file' takes one path
// CHECK-DAG: line_mark_errors.k:16:11: error [SC143E]: '@line' stands on a line of its own, where a declaration or a statement can start
// CHECK-DAG: line_mark_errors.k:18:9: error [SC143E]: '@line' stands on a line of its own
// CHECK-DAG: line_mark_errors.k:6:13: error [SC143E]: '@line' stands on a line of its own
// CHECK-DAG: line_mark_errors.k:7:5: error [SC143E]: '@line' stands on a line of its own
// CHECK-DAG: line_mark_errors.k:10:1: error [SC143E]: '@line' stands on a line of its own
// CHECK-DAG: gen.in:{{[0-9]+}}:5: error [SC143E]: '@file' comes from a macro, whose expansion has no lines of its own to number
