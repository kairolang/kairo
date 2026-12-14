// A record of two zero-sized fields and a byte is one byte at the C ABI:
// on x86_64 it is passed and returned in one 8-bit register, as the u8
// alone would be, with nothing for the zero-sized fields.

struct Marker {}
struct Tagged { var a: Marker; var b: Marker; var x: u8 }

@no_inline
pub fn take(t: Tagged) -> u8 { return t.x }

@no_inline
pub fn make(x: u8) -> Tagged { return Tagged { x: x } }

fn main() -> i32 {
    var t = make(3)
    return take(t)
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: %kairo %s --emit=llvm-ir -O0 --target=x86_64-linux-gnu --cache-dir %t.d
// RUN: %FileCheck %s < %t.d/abi_ir.ll
// CHECK-DAG: define {{.*}}i8 @_ZN6abi_ir4takeENS_6TaggedE(i8 {{[^,]*}}%t.coerce)
// CHECK-DAG: define {{.*}}i8 @_ZN6abi_ir4makeEh(i8 {{[^,]*}}%x)
