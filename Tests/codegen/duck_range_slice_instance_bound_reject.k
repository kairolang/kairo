// A range index bound the instance types as something other than usize is
// that instance's error, reported against the bound; never an internal one.

class Host derives Mixin<Host> {
    fn n(self) -> i32 { return 3; }
}

class <T: type> Mixin {
    inline fn dyn(self) -> *T { return unsafe (&self as *T); }

    pub fn go(self) -> i32 {
        var v: [i32] = [1, 2, 3, 4];
        const s: [const i32;] = v;
        const t = s[1..self.dyn()->n()];
        return t[0];
    }
}

fn main() -> i32 { var h = Host(); return h.go() }

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: { %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: I003E
// CHECK-NOT: I011W
// CHECK: duck_range_slice_instance_bound_reject.k:14:24: error [C115E]: non-constant-expression cannot be narrowed from type 'int' to 'unsigned long{{( long)?}}'
