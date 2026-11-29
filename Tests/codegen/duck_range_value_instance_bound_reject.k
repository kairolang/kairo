// A range value bound the instance types as something that is no integer,
// or as an integer the range's element type cannot hold, is that
// instance's error; never an internal one, never a silent truncation.

class Host derives Mixin<Host> {
    fn f(self) -> f64 { return 3.5; }
    fn n(self) -> i64 { return 3; }
}

class <T: type> Mixin {
    inline fn dyn(self) -> *T { return unsafe (&self as *T); }

    pub fn floats(self) -> i32 {
        var total = 0;
        var r: Range<usize> = 0..self.dyn()->f();
        for i in r { total += 1; }
        return total;
    }

    pub fn narrows(self) -> i32 {
        var start: u8 = 0;
        var total = 0;
        var r = start..self.dyn()->n();
        for i in r { total += 1; }
        return total;
    }
}

fn main() -> i32 { var h = Host(); return h.floats() + h.narrows() }

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: { %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: I003E
// CHECK-NOT: I011W
// CHECK-DAG: duck_range_value_instance_bound_reject.k:15:{{[0-9]+}}: error [C115E]: type 'double' cannot be narrowed
// CHECK-DAG: duck_range_value_instance_bound_reject.k:23:{{[0-9]+}}: error [C115E]: non-constant-expression cannot be narrowed
