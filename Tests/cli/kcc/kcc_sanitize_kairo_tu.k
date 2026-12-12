// kcc's -fsanitize=address instruments a Kairo input as it does a C one: the
// object of `kcc -c` on a .k file calls into the AddressSanitizer runtime.

fn main() -> i32 {
    var a: [i32; 4] = [1, 2, 3, 4]
    return a[0] - 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-x86_64-linux-gnu, llvm-nm
// RUN: rm -f %t.o
// RUN: %kcc --target=x86_64-linux-gnu -fsanitize=address -c %s -o %t.o
// RUN: %nm %t.o | %FileCheck %s
// CHECK: __asan_
