struct Cfg { var data: [i32; 2]  var wide: [i64; 2]  var on: bool }

class <eval A: [i32; 2]> Pair { fn Pair(self) { } }
class <eval A: [i32; 3]> Three { fn Three(self) { } }
class <eval N: usize> Buf { fn Buf(self) { } }
class <eval N: usize, eval A: [i32; N]> Sized { fn Sized(self) { } }
class <eval N: usize> Store {
    pub var data: [i32; N]
    eval fn Store(self) {
        for var i: usize = 0; i < N; ++i { self.data[i] = 0 }
    }
}

eval CFG: Cfg = Cfg { data: [1, 2], wide: [3, 4], on: true }

fn <eval C: Cfg> body() { var a = Pair<C.wide>() }
fn <eval N: usize, eval S: Store<N>> open() { var a = Sized<N, S.data>() }

fn main() -> i32 {
    var a = Pair<CFG.wide>()
    var b = Three<CFG.data>()
    var c = Buf<CFG.data>()
    var d = Pair<CFG.on>()
    var e = Buf<[1, 2]>()
    var f = Buf<Color::Red>()
    var g = Buf<CFG>()
    return 0
}

fn apart(a: Pair<CFG.data>) { var b: Pair<[1, 3]> = a }
enum Color { Red, Green }

// An array that is a field has the type the field has, and is given to a
// parameter element by element: a length only the instance knows gives none.
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: :16:{{[0-9]+}}: error [SC028E]: {{.*}}a '[i64; 2]', not a '[i32; 2]'
// CHECK-DAG: :17:{{[0-9]+}}: error [SC116E]: {{.*}}the array S.data, whose elements are not written out
// CHECK-DAG: :20:{{[0-9]+}}: error [SC028E]: {{.*}}, not a '[i32; 2]'
// CHECK-DAG: :21:{{[0-9]+}}: error [SC028E]: {{.*}}, not a '[i32; 3]'
// CHECK-DAG: :22:{{[0-9]+}}: error [SC028E]: {{.*}}a '[i32; 2]', not a 'usize'
// CHECK-DAG: :23:{{[0-9]+}}: error [SC028E]: {{.*}}, not a '[i32; 2]'
// CHECK-DAG: :24:{{[0-9]+}}: error [SC028E]: {{.*}}[1, 2], not a 'usize'
// CHECK-DAG: :25:{{[0-9]+}}: error [SC028E]: {{.*}}a 'Color', not a 'usize'
// CHECK-DAG: :26:{{[0-9]+}}: error [SC028E]: {{.*}}a 'Cfg', not a 'usize'
// CHECK-DAG: :30:{{[0-9]+}}: error [SC028E]: cannot convert 'Pair<[1, 2]>' to 'Pair<[1, 3]>'
