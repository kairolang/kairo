// `[v; n]` copies the place `v` into every element, so `v` must be
// Copyable; `[make(); n]` builds each element instead.
// A repeat literal into a declared runtime array (`b`) is lowered, and so are
// rows (`g`).
class Conn {
    var id: i32 = 0
    fn Conn(self) { }
    @copy fn Conn(self, other: Self) = delete
}

fn len_of(x: usize) -> usize { return x }

fn main() -> i32 {
    var c = Conn()
    var a = [c; len_of(3)]
    var n = len_of(2)
    var b: [i32; n] = [1; n]
    var g: [[i32; n]; 2]
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: runtime_array_repeat_errors.k:15:14: error [SC408E]: 'Conn' is not Copyable; '[x; n]' copies 'x' into each element
