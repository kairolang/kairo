// A thumbv7 Linux target compiles C and C++ to Thumb-2: clang's driver alone
// would make a thumbv7-linux triple A32, so kcc adds -mthumb, as kairo's own
// cc1 line already takes the triple as written. An ELF object marks its
// code with mapping symbols: `$t` before Thumb code, `$a` before A32. A user
// -marm still wins, and armv7 stays A32. No sysroot is needed: the input
// includes no headers.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, llvm-objdump, shell
// RUN: rm -rf %t && mkdir -p %t/empty
// RUN: printf 'int kairo_thumb_c(int x) { return x * 3 + 1; }\n' > %t/t.c
//
// RUN: %kcc --target=thumbv7-linux-musl --sysroot=%t/empty -Xkairo --sysroot-exact -c %t/t.c -o %t/thumb.o
// RUN: %objdump -t %t/thumb.o | %FileCheck %s --check-prefix=THUMB
// THUMB-NOT: $a
// THUMB: .text {{.*}} $t
// THUMB-NOT: $a
// THUMB: F .text {{.*}} kairo_thumb_c
//
// RUN: %kcc --target=thumbv7-linux-musl --sysroot=%t/empty -Xkairo --sysroot-exact -marm -c %t/t.c -o %t/arm.o
// RUN: %objdump -t %t/arm.o | %FileCheck %s --check-prefix=A32
// RUN: %kcc --target=armv7-linux-musl --sysroot=%t/empty -Xkairo --sysroot-exact -c %t/t.c -o %t/armv7.o
// RUN: %objdump -t %t/armv7.o | %FileCheck %s --check-prefix=A32
// A32-NOT: $t
// A32: .text {{.*}} $a
// A32-NOT: $t
