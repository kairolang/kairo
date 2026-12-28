// rt/stack_limit.c's cold path asks rt/check_fail.c for a runtime array's
// size in bytes, so its object names no function of the program's, and a
// length whose size overflows ends the program with the check's message.
//
// --- lit wiring -----------------------------------------------------------
// REQUIRES: llvm-nm, run-x86_64-linux-gnu
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --target=x86_64-linux-gnu -c --cache-dir %t.d/c -o %t.d/main.o
// RUN: %nm %t.d/c/kairo/stack_limit.o | %FileCheck %s --check-prefix=OBJ --implicit-check-not=__kairo_rta_bytes
// RUN: %kairo %s --target=x86_64-linux-gnu -o %t.d/app
// RUN: %t.d/app > %t.d/out 2>&1; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=MSG < %t.d/out

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

fn work(n: usize) -> u64 {
    var a: [u64; n]
    a[n - 1] = 3
    return a[n - 1] + a[0]
}

fn main() -> i32 {
    return work(len_of(0x4000_0000_0000_0000)) as i32
}

// OBJ: U kairo_rt_array_bytes
// MSG: array of 4611686018427387904 elements of 8 bytes does not fit in memory
