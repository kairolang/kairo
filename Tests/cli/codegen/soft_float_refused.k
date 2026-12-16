// Soft float on x86-64 passes a float in an integer register, which clang's
// va_arg does not know, and has nothing that computes a long double. A float
// read from or passed to `...` and a long double value are errors, in C, C++
// and Kairo, at every -O; what only copies one or is never called compiles.
// i686 passes a variadic float in memory, so only the long double is refused.
// Under an OS the C library's own float functions were compiled with hard
// floats, so a call of one is an error as well; with no OS they are the
// program's.

ffi "c" import "stdio.h"

eval if defined!(ROOT) {
    fn show(x: f64) {
        var h = x as f16
        printf("%d\n", h.sqrt() as i32)
    }
} else {
    fn show(x: f64) {
        unsafe {
            printf("%f\n", x)
        }
    }
}

fn main() -> i32 {
    show(1.5)
    return 0
}

// READ: error{{.*}}va_arg of a floating-point type is not supported with soft float on x86-64
// PASS: error{{.*}}a floating-point argument to a variadic function is not supported with soft float on x86-64
// LIB: error{{.*}}'sin' is the C library's, compiled with hard floats
// ROOT: error{{.*}}'sqrt{{f?}}' is the C library's, compiled with hard floats
// WIDE: error{{.*}}a 'long double' value needs x87, which soft float turns off

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, sysroot-x86_64-linux-musl, sysroot-i686-linux-musl
// RUN: rm -rf %t && mkdir -p %t
// RUN: not %kairo %S/inputs/soft_float_refused.c -c --target=x86_64-linux-musl --kernel-mode --cxx-define=READ -o %t/a.o 2>&1 | %FileCheck %s --check-prefix=READ
// RUN: test ! -e %t/a.o
// RUN: not %kairo %S/inputs/soft_float_refused.cpp -c --target=x86_64-unknown-none-elf --kernel-mode --cxx-define=READ_STRUCT -O2 -o %t/a.o 2>&1 | %FileCheck %s --check-prefix=READ
// RUN: not %kairo %S/inputs/soft_float_refused.c -c --target=x86_64-linux-musl -fsoft-float --cxx-define=PASS -O2 -o %t/a.o 2>&1 | %FileCheck %s --check-prefix=PASS
// RUN: not %kairo %S/inputs/soft_float_refused.c -c --target=x86_64-linux-musl --kernel-mode --cxx-define=WIDE -o %t/a.o 2>&1 | %FileCheck %s --check-prefix=WIDE
// RUN: not %kairo %S/inputs/soft_float_refused.cpp -c --target=x86_64-unknown-none-elf --kernel-mode --cxx-define=WIDE -O2 -o %t/a.o 2>&1 | %FileCheck %s --check-prefix=WIDE
// RUN: not %kairo %S/inputs/soft_float_refused.cpp -c --target=i686-unknown-none-elf -fsoft-float --cxx-define=WIDE -o %t/a.o 2>&1 | %FileCheck %s --check-prefix=WIDE
// RUN: not %kairo %S/inputs/soft_float_refused.cpp -c --target=x86_64-linux-musl --kernel-mode --cxx-define=WIDE_MEMORY -o %t/a.o 2>&1 | %FileCheck %s --check-prefix=WIDE
// RUN: not %kairo %s --target=x86_64-linux-musl --kernel-mode -o %t/k 2>&1 | %FileCheck %s --check-prefix=PASS
// RUN: %kairo %S/inputs/soft_float_refused.c -c --target=x86_64-linux-musl --kernel-mode -o %t/ok.o
// RUN: %kairo %S/inputs/soft_float_refused.cpp -c --target=x86_64-unknown-none-elf --kernel-mode -O2 -o %t/ok2.o
// RUN: %kairo %S/inputs/soft_float_refused.c -c --target=i686-unknown-none-elf -fsoft-float --cxx-define=READ -o %t/ok3.o
// RUN: %kairo %S/inputs/soft_float_refused.c -c --target=x86_64-linux-musl --cxx-define=WIDE -o %t/ok4.o
// RUN: not %kairo %S/inputs/soft_float_refused.c -c --target=x86_64-linux-musl --kernel-mode --cxx-define=LIBRARY -o %t/a.o 2>&1 | %FileCheck %s --check-prefix=LIB
// RUN: not %kairo %S/inputs/soft_float_refused.cpp -c --target=i686-linux-musl -fsoft-float --cxx-define=LIBRARY -O2 -o %t/a.o 2>&1 | %FileCheck %s --check-prefix=LIB
// RUN: %kairo %S/inputs/soft_float_refused.c -c --target=x86_64-unknown-none-elf --kernel-mode --cxx-define=LIBRARY -o %t/ok5.o
// RUN: not %kairo %s -DROOT --target=x86_64-linux-musl --kernel-mode -o %t/r 2>&1 | %FileCheck %s --check-prefix=ROOT
