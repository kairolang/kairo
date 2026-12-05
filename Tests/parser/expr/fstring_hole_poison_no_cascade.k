// A poisoned macro use inside an f-string hole already has its error from the
// preprocessor (R013E, R006E). The hole stays silent, as the same use
// does outside an f-string. A hole with no expression, and a hole whose own
// tokens fail to parse, still report S052E.

macro one!(x) { x }
macro wrap!() { NOPE! }

fn poisoned() {
    var a = f"{NOPE!}"
    var b = f"{(NOPE!)}"
    var c = f"{NOPE!(1, 2)}"
    var d = f"{wrap!()}"
    var e = f"{one!}"
}

fn not_poisoned() {
    var h = f"{}"
    var i = f"{1 +}"
    var j = f"{NOPE!} {}"
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK: fstring_hole_poison_no_cascade.k:10:16: error [R013E]: unknown macro 'NOPE!'
// CHECK: fstring_hole_poison_no_cascade.k:11:17: error [R013E]: unknown macro 'NOPE!'
// CHECK: fstring_hole_poison_no_cascade.k:12:16: error [R013E]: unknown macro 'NOPE!'
// CHECK: fstring_hole_poison_no_cascade.k:13:16: error [R013E]: unknown macro 'NOPE!'
// CHECK: fstring_hole_poison_no_cascade.k:14:16: error [R006E]: macro 'one!' requires arguments
// CHECK: fstring_hole_poison_no_cascade.k:20:16: error [R013E]: unknown macro 'NOPE!'
// CHECK: fstring_hole_poison_no_cascade.k:18:16: error [S052E]: expected an expression inside f-string interpolation '{ }'
// CHECK: fstring_hole_poison_no_cascade.k:19:18: error [S052E]: expected expression after '+'
// CHECK: fstring_hole_poison_no_cascade.k:20:24: error [S052E]: expected an expression inside f-string interpolation '{ }'
