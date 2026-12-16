// -fsoft-float on x86 is the same soft float as --kernel-mode's on x86-64,
// for Kairo and C inputs alike: C compiles with clang's -msoft-float and
// without SSE, a program that mixes the two passes floats between them, and a
// link with no Kairo code takes our helpers too, the C library's reading SSE
// registers. <math.h>'s double_t stays double, so isless() needs no long
// double.

ffi "c" fn quotient(a: f64, b: f64) -> f64

fn main() -> i32 {
    var q = unsafe quotient(2.0, 3.0)
    return if (q == 2.0 / 3.0 && q < 0.7) => (0) else => 1
}

// ASM-LABEL: quotient:
// ASM-NOT: {{xmm|fld|fst}}
// ASM: __divdf3
// BITS: c 3ff2aaaaaaaaaaaa 25 8

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, sysroot-x86_64-linux-musl, run-x86_64-linux-musl
// REQUIRES: sysroot-i686-linux-musl, run-i686-linux-musl
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %S/inputs/soft_float_math.c -S --target=x86_64-linux-musl -fsoft-float -o %t/c.s
// RUN: %FileCheck %s --check-prefix=ASM --input-file=%t/c.s
// RUN: %kairo %S/inputs/soft_float_math.c --target=x86_64-linux-musl -fsoft-float -o %t/c64
// RUN: %t/c64 | %FileCheck %s --check-prefix=BITS
// RUN: %kairo %S/inputs/soft_float_math.c --target=x86_64-linux-musl --kernel-mode -O2 -o %t/k64
// RUN: %t/k64 | %FileCheck %s --check-prefix=BITS
// RUN: %kairo %S/inputs/soft_float_math.c --target=i686-linux-musl -fsoft-float -o %t/c32
// RUN: %t/c32 | %FileCheck %s --check-prefix=BITS
// RUN: %kairo %S/inputs/soft_float_math.c -c --target=x86_64-linux-musl -fsoft-float --cxx-define=main=c_main -o %t/q.o
// RUN: %kairo %s %t/q.o --target=x86_64-linux-musl -fsoft-float -o %t/mix
// RUN: %t/mix
