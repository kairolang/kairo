// `typeof x` as a generic argument has no canonical type there: SC270E, and
// the argument's slot stays empty rather than stopping the compiler.
class <T> Box { var v: i32 = 0 }

fn main() {
    var x = 1
    var b: Box<typeof x>
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: generic_arg_typeof.k:7:16: error [SC270E]: 'typeof' is supported only as the whole declared type of a variable ('var y: typeof x'); write this type out
// CHECK-NOT: unwrap!
