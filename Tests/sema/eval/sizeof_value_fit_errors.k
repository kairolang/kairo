class <eval N: u8> Small { fn Small(self) { } }
class <eval N: usize> Buf { fn Buf(self) { } }
class <eval B: bool> Flag { fn Flag(self) { } }

fn <T> small() { var a = Small<sizeof T>() }

fn main() -> i32 {
    var a = Small<sizeof [i32; 64]>()
    var b = Flag<sizeof i32>()
    small<[u8; 255]>()
    small<[u8; 256]>()
    return 0
}

fn apart(a: Buf<sizeof i32>) { var b: Buf<sizeof i64> = a }

// The number a size is fits the parameter, where it is written or at the
// instance, and names the type that number names.
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: :8:{{[0-9]+}}: error [SC193E]: {{.*}}256, which a 'u8' cannot hold
// CHECK-DAG: :9:{{[0-9]+}}: error [SC028E]: {{.*}}an integer, not a 'bool'
// CHECK-DAG: :11:{{[0-9]+}}: error [SC193E]: {{.*}}256, which a 'u8' cannot hold
// CHECK-DAG: :15:{{[0-9]+}}: error [SC028E]: cannot convert 'Buf<4>' to 'Buf<8>'
