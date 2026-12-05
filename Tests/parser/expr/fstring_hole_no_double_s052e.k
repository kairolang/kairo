// An f-string hole whose own tokens fail to parse reports that failure once.
// The hole's own S052E ("expected an expression inside f-string
// interpolation") is only for a hole that is empty or failed without a
// diagnostic of its own.

fn holes() {
    var x = 1
    var a = f"{)}"
    var b = f"{}"
    var c = f"{1 +}"
    var d = f"{x} {}"
    var e = f"{x +}{)}"
    var f = f"{]} {}"
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK: fstring_hole_no_double_s052e.k:8:16: error [S052E]: expected expression, found ')'
// CHECK: fstring_hole_no_double_s052e.k:9:16: error [S052E]: expected an expression inside f-string interpolation '{ }'
// CHECK: fstring_hole_no_double_s052e.k:10:18: error [S052E]: expected expression after '+'
// CHECK: fstring_hole_no_double_s052e.k:11:20: error [S052E]: expected an expression inside f-string interpolation '{ }'
// CHECK: fstring_hole_no_double_s052e.k:12:18: error [S052E]: expected expression after '+'
// CHECK: fstring_hole_no_double_s052e.k:12:21: error [S052E]: expected expression, found ')'
// CHECK: fstring_hole_no_double_s052e.k:13:16: error [S052E]: expected expression, found ']'
// CHECK: fstring_hole_no_double_s052e.k:13:20: error [S052E]: expected an expression inside f-string interpolation '{ }'
