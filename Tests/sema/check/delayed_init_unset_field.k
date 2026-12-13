// A record that declares no constructor may leave a field unset when the
// field's type has no value to assume (`bool`, a mask, a safe pointer `*T`,
// an array of those, a record of the same kind): braces that leave it out,
// `R()` and `var r: R` build the record, and that field holds no value
// until a store to it. Delayed initialization follows such a field of a
// local to its first read: a read of the field, or of anything holding it
// (a copy of the record, passing it whole, a nested record read whole), on
// a path that has not set it is SC179E at the read, once per binding. A
// field set on every path before the read, a field never read, other
// fields of the record and a whole assignment that sets every field are
// accepted.

struct In { var p: *i32  var n: i32 = 0 }
struct Rec { var p: *i32  var ok: bool  var n: i32 = 0 }
struct Outer { var inner: In  var k: i32 = 0 }
class <T> Gen { pub var v: T  pub var k: i32 = 0 }

fn take(r: Rec) -> i32 { return r.n }
fn take_in(i: In) -> i32 { return i.n }
fn cond() -> bool { return true }

// --- accepted --------------------------------------------------------------

fn written_then_read() -> i32 {
    var x = 1
    var r = Rec{n: 2}
    r.p = &x
    r.ok = true
    return *r.p + take(r)
}

fn never_read() -> i32 {
    var r: Rec
    var o = Outer{k: 3}
    return r.n + o.k + o.inner.n
}

fn every_path(c: bool) -> bool {
    var r = Rec()
    if c { r.ok = true } else { r.ok = false }
    return r.ok
}

fn whole_assign() -> i32 {
    var x = 1
    var r = Rec()
    r = Rec{p: &x, ok: true}
    return take(r)
}

fn nested_set() -> i32 {
    var x = 1
    var o = Outer{}
    o.inner.p = &x
    return take_in(o.inner)
}

fn generic_set() -> bool {
    var g = Gen<bool>{k: 1}
    g.v = true
    return g.v
}

// --- rejected --------------------------------------------------------------

fn unset_bool() -> bool {
    var r = Rec{n: 1}
    return r.ok
}

fn unset_pointer() -> i32 {
    var r: Rec
    return *r.p
}

fn by_copy() -> i32 {
    var x = 1
    var r = Rec{p: &x}
    var c = r
    return c.n
}

fn passed_whole() -> i32 {
    var x = 1
    var r = Rec()
    r.p = &x
    return take(r)
}

fn nested_read() -> i32 {
    var o = Outer{k: 1}
    return take_in(o.inner)
}

fn one_branch() -> bool {
    var r = Rec()
    if cond() { r.ok = true }
    return r.ok
}

fn generic_read() -> bool {
    var g = Gen<bool>{k: 1}
    return g.v
}

fn reassigned() -> bool {
    var x = 1
    var r = Rec{p: &x, ok: true}
    r = Rec{p: &x}
    return r.ok
}

fn main() -> i32 {
    var n = written_then_read() + never_read() + whole_assign() + nested_set()
    if every_path(true) && generic_set() { n += 1 }
    if unset_bool() || one_branch() || generic_read() || reassigned() { n += 1 }
    return n + unset_pointer() + by_copy() + passed_whole() + nested_read()
}

// --- lit wiring -----------------------------------------------------------

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: delayed_init_unset_field.k:68:12: error [SC179E]: 'r.ok' is used before it is set
// CHECK-NEXT: delayed_init_unset_field.k:67:13: note [SC179N]: 'r.ok' is left unset here, and 'bool' has no zero state: a default would have to guess true or false; set it on every path before this use
// CHECK-NEXT: delayed_init_unset_field.k:14:27: note [SC179N]: 'ok' is declared here without an initializer
// CHECK: delayed_init_unset_field.k:73:13: error [SC179E]: 'r.p' is used before it is set
// CHECK-NEXT: delayed_init_unset_field.k:72:9: note [SC179N]: 'r.p' is left unset here, and '*i32' is a safe pointer, which is never null, so it has no default; set it on every path before this use
// CHECK-NEXT: delayed_init_unset_field.k:14:14: note [SC179N]: 'p' is declared here without an initializer
// CHECK: delayed_init_unset_field.k:79:13: error [SC179E]: 'r' is used before its field 'ok' is set
// CHECK-NEXT: delayed_init_unset_field.k:78:13: note [SC179N]: 'r.ok' is left unset here, and 'bool' has no zero state: a default would have to guess true or false; set it on every path before this use
// CHECK-NEXT: delayed_init_unset_field.k:14:27: note [SC179N]: 'ok' is declared here without an initializer
// CHECK: delayed_init_unset_field.k:87:17: error [SC179E]: 'r' is used before its field 'ok' is set
// CHECK-NEXT: delayed_init_unset_field.k:85:13: note [SC179N]: 'r.ok' is left unset here, and 'bool' has no zero state: a default would have to guess true or false; set it on every path before this use
// CHECK-NEXT: delayed_init_unset_field.k:14:27: note [SC179N]: 'ok' is declared here without an initializer
// CHECK: delayed_init_unset_field.k:92:20: error [SC179E]: 'o.inner' is used before its field 'p' is set
// CHECK-NEXT: delayed_init_unset_field.k:91:13: note [SC179N]: 'o.inner.p' is left unset here, and '*i32' is a safe pointer, which is never null, so it has no default; set it on every path before this use
// CHECK-NEXT: delayed_init_unset_field.k:13:13: note [SC179N]: 'p' is declared here without an initializer
// CHECK: delayed_init_unset_field.k:98:12: error [SC179E]: 'r.ok' is used before it is set
// CHECK-NEXT: delayed_init_unset_field.k:96:13: note [SC179N]: 'r.ok' is left unset here, and 'bool' has no zero state: a default would have to guess true or false; set it on every path before this use
// CHECK-NEXT: delayed_init_unset_field.k:14:27: note [SC179N]: 'ok' is declared here without an initializer
// CHECK: delayed_init_unset_field.k:103:12: error [SC179E]: 'g.v' is used before it is set
// CHECK-NEXT: delayed_init_unset_field.k:102:13: note [SC179N]: 'g.v' is left unset here, and 'bool' has no zero state: a default would have to guess true or false; set it on every path before this use
// CHECK-NEXT: delayed_init_unset_field.k:16:{{[0-9]+}}: note [SC179N]: 'v' is declared here without an initializer
// CHECK: delayed_init_unset_field.k:110:12: error [SC179E]: 'r.ok' is used before it is set
// CHECK-NEXT: delayed_init_unset_field.k:109:9: note [SC179N]: 'r.ok' is left unset here, and 'bool' has no zero state: a default would have to guess true or false; set it on every path before this use
// CHECK-NEXT: delayed_init_unset_field.k:14:27: note [SC179N]: 'ok' is declared here without an initializer
