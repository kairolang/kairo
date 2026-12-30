// A range argument with an instance-typed bound has no type of its own, so
// it picks no overload and deduces no generic parameter: two range
// parameters that both take it are ambiguous, as they are for `0..2`, and a
// bare type parameter is not deduced from it.

class Host derives Mixin<Host> {
    fn n(self) -> usize { return 4; }
}

fn <U> echo(x: U) -> i32 { return 0; }

class <T: type> Mixin {
    inline fn dyn(self) -> *T { return unsafe (&self as *T); }

    fn take(self, r: Range<usize>) -> i32 { return 1; }
    fn take(self, r: Range<i32>) -> i32 { return 2; }

    pub fn tied(self) -> i32 {
        return self.take(0..self.dyn()->n());
    }

    pub fn deduced(self) -> i32 {
        return echo(0..self.dyn()->n());
    }
}

fn main() -> i32 {
    var h = Host();
    return h.tied() + h.deduced()
}

// --- lit wiring ---
// RUN: { %kairo -fduck-generics --type-check-only %s 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: I003E
// CHECK-NOT: I011W
// CHECK: duck_range_argument_instance_bound_errors.k:19:16: error [SC064E]: call to 'take' is ambiguous
// CHECK: duck_range_argument_instance_bound_errors.k:23:16: error [SC063E]:
// CHECK-NOT: error [
