struct Box { var data: [i32; 3] }

class <eval A: [i32; 3]> Table { }
class <eval P: *i32> Place { }
class <eval Z: [i32; 0]> Empty { }

fn main() -> i32 {
    var a = Table<[1, 2]>()
    var b = Table<[1, 2, true]>()
    var c = Table<5>()
    var d = Table<(1, 2, 3)>()
    var e = Table<[1, 2, 99999999999]>()
    var f = Table<[0; 4]>()
    return 0
}

fn <eval B: Box> field() -> i32 {
    var t = Table<B.data>()
    return 0
}

fn apart(a: Table<[1, 2, 3]>) {
    var b: Table<[1, 2, 4]> = a
}

// An array argument is a list with the parameter's length, each element a
// value of the element type.
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: :4:{{[0-9]+}}: error [SC116E]: a generic value parameter of type '*i32' is not yet supported
// CHECK-DAG: :5:{{[0-9]+}}: error [SC116E]: a generic value parameter of type '[i32; 0]' is not yet supported
// CHECK-DAG: :8:{{[0-9]+}}: error [SC028E]: {{.*}}a list of 2, and a '[i32; 3]' has 3
// CHECK-DAG: :9:{{[0-9]+}}: error [SC028E]: {{.*}}a list whose element 2 is a 'bool', not a 'i32'
// CHECK-DAG: :10:{{[0-9]+}}: error [SC028E]: {{.*}}5, not a '[i32; 3]'
// CHECK-DAG: :11:{{[0-9]+}}: error [SC028E]: {{.*}}a tuple, not a '[i32; 3]'
// CHECK-DAG: :12:{{[0-9]+}}: error [SC193E]: {{.*}}a list whose element 2 is 99999999999, which a 'i32' cannot hold
// CHECK-DAG: :13:{{[0-9]+}}: error [SC028E]: {{.*}}a list of 4, and a '[i32; 3]' has 3
// CHECK-DAG: :18:{{[0-9]+}}: error [SC116E]: {{.*}}the array B.data, whose elements are not written out
// CHECK-DAG: :23:{{[0-9]+}}: error [SC028E]: cannot convert 'Table<[1, 2, 3]>' to 'Table<[1, 2, 4]>'
