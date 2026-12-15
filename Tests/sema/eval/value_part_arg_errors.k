struct Cfg { var sizes: [usize; 2]  var on: bool }

class <eval N: usize> Buf { fn Buf(self) { } }

eval SIZES: [usize; 3]   = [4, 5, 6]
eval PAIR: (usize, bool) = (7, true)
eval CFG: Cfg            = Cfg { sizes: [1, 2], on: true }
const LATER: [usize; 2]  = [1, 2]

fn main() -> i32 {
    var a = Buf<SIZES[3]>()
    var b = Buf<SIZES[-1]>()
    var c = Buf<SIZES[true]>()
    var d = Buf<PAIR.2>()
    var e = Buf<CFG.sizes[2]>()
    var f = Buf<CFG.on[0]>()
    var g = Buf<LATER[0]>()
    return 0
}

fn <eval A: [usize; 3]> past() { var a = Buf<A[3]>() }

// A part of a constant is read where it is written: an index past the end, a
// field that is not there and a part of a scalar are errors there.
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: :11:{{[0-9]+}}: error [SC192E]: {{.*}}element 3 of a '[usize; 3]', which has 3
// CHECK-DAG: :12:{{[0-9]+}}: error [SC192E]: {{.*}}element -1 of a '[usize; 3]', which has 3
// CHECK-DAG: :13:{{[0-9]+}}: error [SC192E]: {{.*}}an element at true, which is no integer
// CHECK-DAG: :14:{{[0-9]+}}: error [SC192E]: {{.*}}the value before '.2' has no such field
// CHECK-DAG: :15:{{[0-9]+}}: error [SC192E]: {{.*}}element 2 of a '[usize; 2]', which has 2
// CHECK-DAG: :16:{{[0-9]+}}: error [SC192E]: {{.*}}an element of true, which is no array here
// CHECK-DAG: :17:{{[0-9]+}}: error [SC192E]: {{.*}}'LATER' is not an 'eval' constant
// CHECK-DAG: :21:{{[0-9]+}}: error [SC192E]: {{.*}}element 3 of a '[usize; 3]', which has 3
