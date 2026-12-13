// Delayed initialization follows a field left unset only in a local. A
// value that leaves a field with no value to assume unset (braces that
// leave it out, `R()` of a record that declares no constructor) and is
// used whole where it is built (returned, passed, a global's initializer)
// has that field read before anything can set it: SC179E at the value. A
// global declared without an initializer of such a record is SC179E at its
// declaration, as for any type with no default. Braces that give every
// such field are accepted anywhere.

struct Rec { var p: *i32  var ok: bool  var n: i32 = 0 }
class <T> Gen { pub var v: T  pub var k: i32 = 0 }

var g_braces = Rec{n: 1}
var g_none: Rec

fn take(r: Rec) -> i32 { return r.n }

fn returned() -> Rec {
    return Rec{n: 2}
}

fn passed() -> i32 {
    return take(Rec())
}

fn generic() -> Gen<bool> {
    return Gen<bool>{k: 1}
}

fn full() -> i32 {
    var x = 1
    return take(Rec{p: &x, ok: false})
}

fn main() -> i32 {
    return take(returned()) + passed() + generic().k + full()
}

// --- lit wiring -----------------------------------------------------------

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: delayed_init_unset_field_whole.k:13:16: error [SC179E]: this 'Rec' is used before its field 'p' is set, and '*i32' is a safe pointer, which is never null, so it has no default; give 'p' a value here, or build the value in a local and set 'p' before using it
// CHECK-DAG: delayed_init_unset_field_whole.k:14:1: error [SC179E]: 'g_none' is declared without an initializer, and 'Rec' has no default constructor: the implicit one cannot build field 'p', which has no initializer ('*i32' is a safe pointer, which is never null, so it has no default); Kairo has no uninitialized variables
// CHECK-DAG: delayed_init_unset_field_whole.k:19:12: error [SC179E]: this 'Rec' is used before its field 'p' is set, and '*i32' is a safe pointer, which is never null, so it has no default; give 'p' a value here, or build the value in a local and set 'p' before using it
// CHECK-DAG: delayed_init_unset_field_whole.k:23:17: error [SC179E]: this 'Rec' is used before its field 'p' is set, and '*i32' is a safe pointer, which is never null, so it has no default; give 'p' a value here, or build the value in a local and set 'p' before using it
// CHECK-DAG: delayed_init_unset_field_whole.k:27:12: error [SC179E]: this 'Gen<bool>' is used before its field 'v' is set, and 'bool' has no zero state: a default would have to guess true or false; give 'v' a value here, or build the value in a local and set 'v' before using it
