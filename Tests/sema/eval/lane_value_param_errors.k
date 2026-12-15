type F4 = __builtin_f32x4
type I4 = __builtin_i32x4
type M4 = __builtin_m32x4

class <eval K: F4> Filter { }
class <eval K: I4> Whole { }
class <eval M: M4> Mask { }

eval OTHER: I4 = [1, 2, 3, 4]

fn main() -> i32 {
    var a = Filter<[1.0, 2.0]>()
    var b = Filter<[1.0, 2.0, 3.0, true]>()
    var c = Whole<[1, 2, 3, 99999999999]>()
    var d = Mask<[true, false, 1, true]>()
    var e = Filter<1.0>()
    var f = Filter<OTHER>()
    var g: Filter<[1.0, 0.0, 1.0, 1.0]> = Filter<[1.0, -0.0, 1.0, 1.0]>()
    return 0
}

fn mixed(a: Filter<[1.0, 2.0, 3.0, 4.0]>) {
    var b: Filter<[1.0, 2.0, 3.0, 5.0]> = a
}

// A list has one element per lane, each a value of the lane's type (`bool`
// for a mask).
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: :12:20: error [SC028E]: 'K' is a value parameter of type '__builtin_f32x4', and this argument is a list of 2, and a '__builtin_f32x4' has 4
// CHECK-DAG: :13:20: error [SC028E]: {{.*}}a list whose element 3 is a 'bool', not a 'f32'
// CHECK-DAG: :14:19: error [SC193E]: {{.*}}a list whose element 3 is 99999999999, which a 'i32' cannot hold
// CHECK-DAG: :15:18: error [SC028E]: {{.*}}a list whose element 2 is an integer, not a 'bool'
// CHECK-DAG: :16:20: error [SC028E]: {{.*}}this argument is 1.0, not a '__builtin_f32x4'
// CHECK-DAG: :17:20: error [SC028E]: {{.*}}this argument is a '__builtin_i32x4', not a '__builtin_f32x4'
// CHECK-DAG: :18:43: error [SC028E]: cannot convert 'Filter<[1.0, -0.0, 1.0, 1.0]>' to 'Filter<[1.0, 0.0, 1.0, 1.0]>'
// CHECK-DAG: :23:43: error [SC028E]: cannot convert 'Filter<[1.0, 2.0, 3.0, 4.0]>' to 'Filter<[1.0, 2.0, 3.0, 5.0]>'
