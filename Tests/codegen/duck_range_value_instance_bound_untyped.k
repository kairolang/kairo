// A range value whose bound only the instance can type, with no other
// bound of a type of its own and no expected range type, has no element
// type to be built as: one error at the range, and nothing after it from
// the uses of the local it initialises. An argument is typed before its
// parameter is chosen, so it is such a range too. An eval for over such a
// bound cannot run at compile time.

class Host derives Mixin<Host> {
    fn n(self) -> usize { return 4; }
}

class <T: type> Mixin {
    inline fn dyn(self) -> *T { return unsafe (&self as *T); }

    fn take(self, r: Range<usize>) -> i32 { return 0; }

    pub fn stored(self) -> i32 {
        var total = 0;
        var r = 0..self.dyn()->n();
        for i in r { total += 1; }
        return total;
    }

    pub fn folded(self) -> i32 {
        var total = 0;
        var r = (1 + 1)..=self.dyn()->n();
        for i in r { total += 1; }
        return total;
    }

    pub fn both(self) -> i32 {
        var total = 0;
        var r = self.dyn()->n()..self.dyn()->n();
        for i in r { total += 1; }
        return total;
    }

    pub fn passed(self) -> i32 {
        return self.take(0..self.dyn()->n());
    }

    pub fn unrolled(self) -> i32 {
        var total = 0;
        eval for i in 0..self.dyn()->n() { total += 1; }
        return total;
    }
}

fn main() -> i32 {
    var h = Host();
    return h.stored() + h.folded() + h.both() + h.passed() + h.unrolled()
}

// --- lit wiring ---
// RUN: { %kairo -fduck-generics --type-check-only %s 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: I003E
// CHECK-NOT: I011W
// CHECK: duck_range_value_instance_bound_untyped.k:19:17: error [SC383E]: this range has no element type: a bound is typed only per instance and the other bound has no type of its own
// CHECK-NEXT: duck_range_value_instance_bound_untyped.k:19:20: note [{{[A-Z0-9]+}}]: the instance types this bound
// CHECK-NEXT: duck_range_value_instance_bound_untyped.k:19:17: note [{{[A-Z0-9]+}}]: give a bound a type of its own ('0 as usize..') or declare the range's type ('var r: Range<usize> = ...')
// CHECK-NOT: error
// CHECK: duck_range_value_instance_bound_untyped.k:26:{{[0-9]+}}: error [SC383E]: this range has no element type
// CHECK-NOT: error
// CHECK: duck_range_value_instance_bound_untyped.k:33:17: error [SC383E]: this range has no element type
// CHECK-NOT: error
// CHECK: duck_range_value_instance_bound_untyped.k:39:26: error [SC383E]: this range has no element type
// CHECK-NOT: error
// CHECK: duck_range_value_instance_bound_untyped.k:44:26: error [SC192E]: the upper bound of an 'eval for' range must be evaluable at compile time
// CHECK-NOT: error
