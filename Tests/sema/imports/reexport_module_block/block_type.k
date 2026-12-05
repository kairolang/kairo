import self::lib::foo
fn main() {
    var t: foo::Util::T = foo::mk()
}

// --- lit wiring -----------------------------------------------------------
// The type path asks the same re-exports as the value path: T is foo's
// through its pub import, never Util's.
// RUN: cd %S && { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: block_type.k:3:23: error [R025E]: no type named 'T' in 'Util'
