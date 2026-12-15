// A `pub ffi import` re-exports every name of its header closure, whether or
// not another, private import of the same file reaches the same header, before
// it or after it, a variable's among them; the private import's own names stay
// the file's.
import priv_then_pub
import pub_then_priv

fn both() -> i32 {
    return priv_then_pub::base() + priv_then_pub::more() + pub_then_priv::base()
}

fn vars() -> i32 { return priv_then_pub::cap + pub_then_priv::cap }

fn hidden() -> i32 { return pub_then_priv::more() }

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S && { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: reexport.k:14:44: error [R025E]: no member named 'more' in module 'pub_then_priv'
