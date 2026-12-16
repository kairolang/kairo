// The instance a construction infers is checked as a written one is.
interface Area {
    fn area(const self) -> i32
}

class <T impl Area> Bound {
    pub fn Bound(self, v: T) { }
}

class <T> Clause requires T impl Area {
    pub fn Clause(self, v: T) { }
}

class <T> Tie {
    pub fn Tie(self, a: T, b: i32) { }
    pub fn Tie(self, a: i32, b: T) { }
}

class <T> Box {
    pub fn Box(self, v: T) { }
}

fn <U> open(u: U) {
    var a = Bound(u)
}

fn main() -> i32 {
    var a           = Bound(3)
    var b           = Clause(3)
    var c           = Tie(1, 2)
    var d           = Box(null)
    var e           = Box([])
    var f           = Box({})
    var g: Box<i64> = Box(4)
    var h           = Tie(1, 2.5)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not="error ["
// CHECK-DAG: :24:{{[0-9]+}}: error [R051E]: 'Bound' needs 'U' to implement 'Area'
// CHECK-DAG: :28:{{[0-9]+}}: error [SC162E]: 'i32' does not conform to 'Area'
// CHECK-DAG: :29:{{[0-9]+}}: error [SC162E]: 'i32' does not conform to 'Area'
// CHECK-DAG: :30:{{[0-9]+}}: error [SC064E]: call to 'Tie' is ambiguous
// CHECK-DAG: :31:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'Box'
// CHECK-DAG: :32:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'Box'
// CHECK-DAG: :33:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'Box'
// CHECK-DAG: :34:{{[0-9]+}}: error [SC028E]: cannot convert 'Box<i32>' to 'Box<i64>'
