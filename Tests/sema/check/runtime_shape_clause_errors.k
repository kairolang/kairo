// A runtime-shaped class's constructor gives the lengths before the object
// exists, in a shape clause after its parameters: every length field once,
// from the parameters (SC459E otherwise, also for a clause anywhere but on
// a constructor of a runtime-shaped type). Calling a constructor with no
// clause leaves the lengths unknown (SC458E). `shape` and `view` stay
// ordinary names.
class Buf {
    var n: u32
    var b: [u8; n]
    var tag: i32 = 0

    fn Buf(self, src: [const u8;]) shape { n: src.size() as u32 } {
        self.tag = 1
    }

    fn Buf(self, k: u32, j: u32) shape { n: k, n: j } { }
    fn Buf(self, k: u64) shape { } { }
    fn Buf(self, k: i8) shape { tag: 3, n: 1 } { }
    fn Buf(self, k: i16) shape { n: self.n } { }
    fn Buf(self, k: i64) { }
    fn m(self) shape { n: 1 } { }
}

struct Plain {
    var a: i32
    fn Plain(self) shape { a: 1 } { }
}

fn shape(x: i32) -> i32 { return x }

fn main() -> i32 {
    var b = Buf(3 as i64)
    var view = 4
    return shape(view)
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: runtime_shape_clause_errors.k:7:7: error [SC116E]: the runtime-shaped type 'Buf' (computed, 1 runtime field) is not yet supported
// CHECK-DAG: runtime_shape_clause_errors.k:16:48: error [SC459E]: the shape clause must give each length field once: 'n' is given twice
// CHECK-DAG: runtime_shape_clause_errors.k:17:26: error [SC459E]: the shape clause must give each length field once: 'n' is missing
// CHECK-DAG: runtime_shape_clause_errors.k:18:33: error [SC459E]: the shape clause must give each length field once: 'tag' is not a length field of 'Buf'
// CHECK-DAG: runtime_shape_clause_errors.k:19:37: error [SC459E]: the shape clause runs before the object exists; it cannot read 'self'
// CHECK-DAG: runtime_shape_clause_errors.k:21:16: error [SC459E]: a shape clause gives the lengths of a runtime-shaped struct or class; it belongs only on one of its constructors
// CHECK-DAG: runtime_shape_clause_errors.k:26:20: error [SC459E]: a shape clause gives the lengths of a runtime-shaped struct or class; it belongs only on one of its constructors
// CHECK-DAG: runtime_shape_clause_errors.k:32:13: error [SC458E]: 'Buf' has a runtime-sized field; this constructor needs a shape clause giving 'n'
// CHECK-DAG: runtime_shape_clause_errors.k:20:8: note [SC458N]: the constructor is declared here
