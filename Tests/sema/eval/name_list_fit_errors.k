class <eval P: (usize, usize)> Span { fn Span(self) { } }
class <eval A: [u8; 2]> Two { fn Two(self) { } }

eval WIDE: usize = 300

fn <eval N: usize> narrow() { var a = Span<[N; 2]>() }
fn <eval N: usize> wide() { var a = Two<[N; 2]>() }

fn main() -> i32 {
    var a = Two<[WIDE; 2]>()
    var b = Two<[WIDE]>()
    var c = Two<[u8; 2]>()
    wide<200>()
    wide<300>()
    return 0
}

fn apart(a: Two<[1, 2]>) { var b: Two<[2; 2]> = a }

// A list of names is as long as its parameter, each a value of the element
// type, where it is written or at the use that gives the names.
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: :6:{{[0-9]+}}: error [SC028E]: {{.*}}a list, not a '{{.*}}'
// CHECK-DAG: :10:{{[0-9]+}}: error [SC193E]: {{.*}}a list whose element 0 is 300, which a 'u8' cannot hold
// CHECK-DAG: :11:{{[0-9]+}}: error [SC028E]: {{.*}}a list of 1, and a '[u8; 2]' has 2
// CHECK-DAG: :12:{{[0-9]+}}: error [R060E]: 'A' is a generic value parameter; it takes a compile-time value, not a type
// CHECK-DAG: :14:{{[0-9]+}}: error [SC193E]: {{.*}}300, which a 'u8' cannot hold
// CHECK-DAG: :18:{{[0-9]+}}: error [SC028E]: cannot convert 'Two<[1, 2]>' to 'Two<[2, 2]>'
