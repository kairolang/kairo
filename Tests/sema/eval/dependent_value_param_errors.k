pub enum Color { Red, Green }
pub enum Shape { Round }

pub class <T> Pair {
    pub var a: T
    pub var b: T
    eval fn Pair(self, a: T, b: T) {
        self.a = a
        self.b = b
    }
}

pub class Point {
    pub var x: i32
    eval fn Point(self, x: i32) { self.x = x }
}

class <T, eval V: T> Const { fn Const(self) { } }
class <T, eval P: Pair<T>> Holder { fn Holder(self) { } }
class <eval C: Color> Paint { fn Paint(self) { } }
class <eval P: Point> At { fn At(self) { } }
fn <T, eval V: T> value() -> i32 { return 1 }

fn main() -> i32 {
    var a = Const<i32, 1.5>()
    var b = Const<u8, 256>()
    var c = Const<bool, 1>()
    var d = Const<Color, Shape::Round>()
    var e = Const<Color, 1>()
    var f = Const<Point, Pair<i32>(1, 2)>()
    var g = Const<*i32, 0>()
    var h = Holder<i32, Pair<i64>(1, 2)>()
    var i = value<i32, true && false>() + value<i32, 2.5>()
    var j = Paint<Shape::Round>()
    var k = Paint<0>()
    var l = At<3>()
    return 0
}

fn mixed(x: Const<i32, 1>) {
    var y: Const<i64, 1> = x
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: :25:24: error [SC028E]: 'V' is a value parameter of type 'i32', and this argument is a float, not a 'i32'
// CHECK-DAG: :26:23: error [SC193E]: 'V' is a value parameter of type 'u8', and this argument is 256, which a 'u8' cannot hold
// CHECK-DAG: :27:25: error [SC028E]: 'V' is a value parameter of type 'bool', and this argument is an integer, not a 'bool'
// CHECK-DAG: :28:26: error [SC028E]: 'V' is a value parameter of type 'Color', and this argument is a 'Shape', not a 'Color'
// CHECK-DAG: :29:26: error [SC028E]: 'V' is a value parameter of type 'Color', and this argument is 1, not a 'Color'
// CHECK-DAG: :30:26: error [SC028E]: 'V' is a value parameter of type 'Point', and this argument is a 'Pair<i32>', not a 'Point'
// CHECK-DAG: :31:25: error [SC116E]: 'V' is a value parameter of type '*i32', and this argument is a value of type '*i32', which is not yet supported
// CHECK-DAG: :32:25: error [SC028E]: 'P' is a value parameter of type 'Pair<i32>', and this argument is a 'Pair<i64>', not a 'Pair<i32>'
// CHECK-DAG: :33:{{[0-9]+}}: error [SC063E]: {{.*}}
// CHECK-DAG: :34:19: error [SC028E]: 'C' is a value parameter of type 'Color', and this argument is a 'Shape', not a 'Color'
// CHECK-DAG: :35:19: error [SC028E]: 'C' is a value parameter of type 'Color', and this argument is 0, not a 'Color'
// CHECK-DAG: :36:16: error [SC028E]: 'P' is a value parameter of type 'Point', and this argument is 3, not a 'Point'
// CHECK-DAG: :41:28: error [SC028E]: cannot convert 'Const<i32, 1>' to 'Const<i64, 1>'
