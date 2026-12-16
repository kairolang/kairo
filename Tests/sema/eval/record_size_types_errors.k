// A plain record's size in a type is its number, so a type of another number
// is another type. The sizes left to the backend (a class with a base, an enum
// with payloads, a generic instance) are no number here.
struct P {
    pub var a: i32
    pub var b: i32
}

class <eval N: usize> Buf {
    fn Buf(self) { }
}

class Base { pub var a: i64 = 0 }
class Derived derives Base { pub var b: i64 = 0 }
enum Load { One { a: i32 }, Two }
struct <T> Wrap { pub var v: T }
type Wide = Wrap<i64>

fn four(const b: Buf<4>) { }
fn eight(const b: Buf<8>) { }
fn sixteen(const b: Buf<16>) { }

fn main() -> i32 {
    four(Buf<sizeof P>())
    eight(Buf<sizeof P>())
    sixteen(Buf<sizeof Derived>())
    eight(Buf<sizeof Load>())
    eight(Buf<sizeof Wide>())
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: record_size_types_errors.k:24:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'four'
// CHECK-DAG: record_size_types_errors.k:26:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'sixteen'
// CHECK-DAG: record_size_types_errors.k:27:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'eight'
// CHECK-DAG: record_size_types_errors.k:28:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'eight'
