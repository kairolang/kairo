struct Point { var x: i32  var y: i32 }
struct Other { var x: i32  var y: i32 }

class <eval P: Point> At { }
class <eval S: (i32, bool)> Span { }

fn main() -> i32 {
    var c = At<Other { x: 1, y: 2 }>()
    var d = At<(1, 2)>()
    var e = Span<(1, 2)>()
    var f = Span<(1, true, 3)>()
    var g = Span<(true, true)>()
    return 0
}

fn apart(a: At<Point { x: 1, y: 2 }>) {
    var b: At<Point { x: 2, y: 1 }> = a
}

// A struct argument is a value of the parameter's struct, and a tuple has a
// value of each element's type.
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: :8:{{[0-9]+}}: error [SC028E]: {{.*}}this argument is a 'Other', not a 'Point'
// CHECK-DAG: :9:{{[0-9]+}}: error [SC028E]: {{.*}}a tuple, not a 'Point'
// CHECK-DAG: :10:{{[0-9]+}}: error [SC028E]: {{.*}}a tuple whose element 1 is an integer, not a 'bool'
// CHECK-DAG: :11:{{[0-9]+}}: error [SC028E]: {{.*}}a tuple of 3, and a '(i32, bool)' has 2
// CHECK-DAG: :12:{{[0-9]+}}: error [SC028E]: {{.*}}a tuple whose element 0 is a 'bool', not a 'i32'
// CHECK-DAG: :17:{{[0-9]+}}: error [SC028E]: cannot convert 'At<Point { x: 1, y: 2 }>' to 'At<Point { x: 2, y: 1 }>'
