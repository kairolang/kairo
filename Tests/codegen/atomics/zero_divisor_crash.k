// Dividing an atomic by zero crashes as it does for a plain integer: the loop
// that does the update leaves by the crash, not by going round.

@no_inline
fn divide(n: *atomic i64, by: i64) {
    *n /= by
}

fn main() -> i32 {
    var n: atomic i64 = 8
    divide(&n, 2)
    if n != 4 {
        return 7
    }

    divide(&n, 0)
    return 0
}

// --- lit wiring ---
// REQUIRES: host-linux
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: not --crash prlimit --core=1:1 %t.exe
//
// RUN: %kairo %s --print-ir-no-deps | %FileCheck %s
// CHECK: __kairo_atomic_cas_weak
