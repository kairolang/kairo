// The binder of a loop over a range whose bound only the instance can type
// has that instance's type, so it takes no written type.

class Host derives Mixin<Host> {
    fn n(self) -> usize { return 3; }
}

class <T: type> Mixin {
    inline fn dyn(self) -> *T { return unsafe (&self as *T); }

    pub fn typed_binder(self) -> i32 {
        var total = 0;
        for i: i64 in 0..self.dyn()->n() { total += 1; }
        return total;
    }
}

fn main() -> i32 { var h = Host(); return h.typed_binder() }

// --- lit wiring ---
// RUN: { %kairo -fduck-generics --type-check-only %s 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: I003E
// CHECK: duck_range_for_instance_bound_binder.k:13:13: error [SC001E]: a loop over a range whose bound only the instance can type binds one name or '_'
