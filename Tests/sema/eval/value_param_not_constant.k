class <eval B: bool> Flag { }
struct Point { var x: i32  var y: i32 }
class <eval P: Point> At { }

const LATER = true

fn main() -> i32 {
    var i = Flag<LATER>()
    var j = Flag<true && 1>()
    var a = In<On { x: 1 }>()
    var b = At<Point { x: 1, y: true }>()
    var c = At<Point { x: 1, y: 99999999999 }>()
    var d = At<Point { x: 1, y: 2, z: 3 }>()
    return 0
}

struct Box { var data: [i32; 2] }
class <eval B: Box> Keep { }
fn <eval A: [i32; 2]> inside() { var b = Keep<Box { data: A }>() }

struct On { var x: i32  var on: bool }
class <eval P: On> In { }

// What no compile-time value can be made of is refused where it is written: a
// `const`, an operand that is no `bool`, and a struct literal with a field of
// another type, or one left out that has no default.
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: :8:18: error [SC192E]: {{.*}}'LATER'
// CHECK-DAG: :9:18: error [SC192E]: {{.*}}
// CHECK-DAG: :10:{{[0-9]+}}: error [SC192E]: {{.*}}field 'on' has no value here and no default
// CHECK-DAG: :11:{{[0-9]+}}: error [SC192E]: {{.*}}field 'y' is a 'bool', not a 'i32'
// CHECK-DAG: :12:{{[0-9]+}}: error [SC192E]: {{.*}}field 'y' is 99999999999, which a 'i32' cannot hold
// CHECK-DAG: :13:{{[0-9]+}}: error [SC192E]: {{.*}}a field is not one of 'Point', or is written twice
// CHECK-DAG: :19:{{[0-9]+}}: error [SC192E]: {{.*}}field 'data' is the array A, whose elements are not written out
