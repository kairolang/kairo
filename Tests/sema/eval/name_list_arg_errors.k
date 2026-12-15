struct Box { var data: [i32; 2] }

class <eval P: (usize, usize)> Span { fn Span(self) { } }
class <eval A: [u8; 2]> Two { fn Two(self) { } }
class <eval B: Box> Keep { fn Keep(self) { } }
class <T> Hold { fn Hold(self) { } }

eval WIDE: usize = 300

fn <eval N: usize, eval M: usize> mixed() { var a = Span<(N, i32)>() }
fn <eval N: usize> typed() { var a = Hold<(N, N)>() }
fn <eval N: usize> list() { var a = Hold<[N; 2]>() }
fn <eval N: usize> under() { var a = Hold<[*N]>() }
fn <eval N: usize, eval K: usize> count() { var a = Two<[N; K]>() }
fn <eval A: [i64; 2]> other() { var a = Keep<Box { data: A }>() }
fn <eval N: usize, eval A: [i32; N]> open() { var a = Keep<Box { data: A }>() }
fn <eval N: usize> written(a: Hold<(N, N)>) { }
fn named() { var b = Hold<[WIDE]>() }

// Names in a tuple or an array are values only where a value goes, and all of
// them: one for a type parameter, or beside a type, is the error it is alone.
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: :10:59: error [R023E]: 'N' is a value parameter and cannot be used as a type
// CHECK-DAG: :11:44: error [R023E]: 'N' is a value parameter and cannot be used as a type
// CHECK-DAG: :12:43: error [R023E]: 'N' is a value parameter and cannot be used as a type
// CHECK-DAG: :13:45: error [R023E]: 'N' is a value parameter and cannot be used as a type
// CHECK-DAG: :14:{{[0-9]+}}: error [SC192E]: {{.*}}a repeated value here has a constant count, at most 1024
// CHECK-DAG: :15:{{[0-9]+}}: error [SC192E]: {{.*}}field 'data' is a '[i64; 2]', not a '[i32; 2]'
// CHECK-DAG: :16:{{[0-9]+}}: error [SC192E]: {{.*}}field 'data' is the array A, whose elements are not written out
// CHECK-DAG: :17:37: error [R023E]: 'N' is a value parameter and cannot be used as a type
// CHECK-DAG: :18:28: error [R023E]: 'WIDE' does not name a type
