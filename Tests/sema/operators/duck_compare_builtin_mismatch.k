// A `: type` body (only with -fduck-generics) compares two values whose
// types are both written builtins and do not unify: SC033E at the
// definition, as in a body with no type parameter. One side is read off a
// member call whose argument has no type of its own, which the check
// used to leave to the instance. A pair that does unify stays accepted.
// RUN: { %kairo -fduck-generics --type-check-only --error-format=basic %s 2>&1 || true; } | %FileCheck %s

class <T: type> P {
    var d: T
    fn a(self, q: i32) -> u32 { return 1 }
    fn b(self, q: i32) -> i32 { return 1 }
    fn same(self, q: i32) -> u32 { return 2 }

    fn run(self) -> bool {
        var t = self.d.v()
        var i: i32 = 1
        // CHECK: duck_compare_builtin_mismatch.k:[[#@LINE+1]]:{{[0-9]+}}: error [SC033E]
        var y = self.a(t) == self.b(t)
        // CHECK: duck_compare_builtin_mismatch.k:[[#@LINE+1]]:{{[0-9]+}}: error [SC033E]
        var w = self.a(t) == i
        var ok = self.a(t) == self.same(t)
        return y && w && ok
    }
}

fn main() -> i32 { return 0 }
