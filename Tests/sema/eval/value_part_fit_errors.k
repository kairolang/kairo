class <eval N: usize> Buf { fn Buf(self) { } }
class <eval B: bool> Flag { fn Flag(self) { } }

eval SIZES: [usize; 3]   = [4, 5, 6]
eval PAIR: (usize, bool) = (7, true)

fn apart(a: Buf<SIZES[0]>) { var b: Buf<SIZES[1]> = a }

fn <eval A: [usize; 3], eval I: usize> at() { var a = Buf<A[I]>() }
fn <eval A: [u8; 2]> flag() { var a = Flag<A[0]>() }

fn main() -> i32 {
    var a = Flag<PAIR.0>()
    at<[1, 2, 3], 2>()
    at<[1, 2, 3], 3>()
    return 0
}

// A part of a constant is of its field's or element's type, and an index the
// instance gives is checked at the use.
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: :7:{{[0-9]+}}: error [SC028E]: cannot convert 'Buf<4>' to 'Buf<5>'
// CHECK-DAG: :10:{{[0-9]+}}: error [SC028E]: {{.*}}a 'u8', not a 'bool'
// CHECK-DAG: :13:{{[0-9]+}}: error [SC028E]: {{.*}}an integer, not a 'bool'
// CHECK-DAG: :15:{{[0-9]+}}: error [SC193E]: {{.*}}element 3 of a '[usize; 3]', which has 3
