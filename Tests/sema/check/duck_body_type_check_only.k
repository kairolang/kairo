// In a `<D: type>` body, --type-check-only reports every error in a call
// whose callee does not depend on D, as it does in any other body: a `*X?`
// passed to a `*X` parameter (SC265E) and a member that does not exist on a
// concrete receiver (R025E), also beside an argument reached through D. A
// call whose receiver is reached through D is the instance's and is checked
// only at code generation, so the same `*X?` argument draws nothing there.

class X { pub var v: i32 = 0 }
class Util { pub fn is_numeric(self, t: *X) -> bool { return t->v == 0 } }
fn take(t: *X) -> bool { return t->v == 0 }
fn take2(a: i32, t: *X) -> bool { return t->v == a }

class <D: type> Mixin {
    pub fn dyn(self) -> unsafe *D { return unsafe ((&self) as *D) }
    pub fn helper(self, a: i32, t: *X) -> bool { return t->v == a }

    // not dependent: reported
    pub fn free_call(self, p: *X?) -> bool { return take(p) }
    pub fn no_member(self, x: *X) -> i32 { return x->nope() }
    pub fn bound_receiver(self, p: *X?) -> bool {
        var u: *Util = &self.dyn()->tu
        return u->is_numeric(p)
    }

    // dependent: the instance's (receiver); the other two only beside a dependent argument
    pub fn dep_receiver(self, p: *X?) -> bool { return self.dyn()->tu.is_numeric(p) }
    pub fn dep_free_arg(self, p: *X?) -> bool { return take2(self.dyn()->n, p) }
    pub fn dep_member_arg(self, p: *X?) -> bool { return self.helper(self.dyn()->n, p) }
}

class Host derives Mixin<Host> {
    pub var tu: Util
    pub var n:  i32 = 0
}

fn main() -> i32 {
    var h: Host
    var x: X
    var p: *X? = &x
    return h.free_call(p) as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -fduck-generics --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK-DAG: duck_body_type_check_only.k:18:58: error [SC265E]: 'p' may be null here
// CHECK-DAG: duck_body_type_check_only.k:19:54: error [R025E]: no member named 'nope' in 'X'
// CHECK-DAG: duck_body_type_check_only.k:22:30: error [SC265E]: 'p' may be null here
// CHECK-DAG: duck_body_type_check_only.k:27:77: error [SC265E]: 'p' may be null here
// CHECK-DAG: duck_body_type_check_only.k:28:85: error [SC265E]: 'p' may be null here
