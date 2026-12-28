// An array literal of a length only the instance knows is counted in the
// generic method that a call through an interface bound runs.

interface Show {
    fn <U> gen(const self, u: U) -> i32
}

class <eval K: usize> Arr { pub var g: i32 = 0 }
extend <eval K: usize> Arr<K> impl Show {
    pub fn <U> gen(const self, u: U) -> i32 {
        var a: [i32; K] = [1, 2, 3]
        return a[0]
    }
}

fn <B impl Show> member(b: *const B) -> i32 {
    return b->gen(1.5)
}

fn main() -> i32 {
    var a = Arr<3> { }
    var c = Arr<2> { }
    var n = member(const &a)
    return n + member(const &c)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK: k:24:{{[0-9]+}}: error [SC079E]: array literal has 3 element(s), but '[i32; 2]' needs 2
// CHECK-NOT: error
