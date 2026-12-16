// Where f128's helpers come from. With no OS or under soft float the runtime
// compiles them from compiler-rt; a Linux link takes the C library's
// toolchain's, --freestanding too, and compiles none. The type itself is
// there for Kairo, C and C++ on x86 with no OS, as everywhere else.

pub fn add(a: f128, b: f128) -> f128 {
    return a * b + a
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-linux, host-x86_64, sysroot-x86_64-linux-musl
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %s -c --target=x86_64-unknown-none-elf -o %t/x64.o
// RUN: %kairo %s -c --target=i686-unknown-none-elf -o %t/x86.o
// RUN: %kairo %S/inputs/f128.c -S --target=x86_64-unknown-none-elf -o %t/c.s
// RUN: %FileCheck %s --check-prefix=C --input-file=%t/c.s
// C: __multf3
// RUN: %kairo %S/inputs/f128.cpp -S --target=i686-unknown-none-elf -o %t/cxx.s
// RUN: %FileCheck %s --check-prefix=C --input-file=%t/cxx.s
// RUN: %kairo %S/../../os/inputs/f128_program.k --target=x86_64-linux-musl --verbose -o %t/linux 2> %t/linux.log
// RUN: %t/linux | %FileCheck %s --check-prefix=VALUES
// RUN: %FileCheck %s --check-prefix=NONE --input-file=%t/linux.log --allow-empty
// RUN: %kairo %S/../../os/inputs/f128_program.k --freestanding --target=x86_64-linux-musl --verbose -o %t/free 2> %t/free.log
// RUN: %t/free | %FileCheck %s --check-prefix=VALUES
// RUN: %FileCheck %s --check-prefix=NONE --input-file=%t/free.log --allow-empty
// NONE-NOT: /multf3.o
// RUN: %kairo %S/../../os/inputs/f128_program.k -DNO_F16 --kernel-mode --target=x86_64-linux-musl --verbose -o %t/soft 2> %t/soft.log
// RUN: %t/soft | %FileCheck %s --check-prefix=VALUES
// RUN: %FileCheck %s --check-prefix=OURS --input-file=%t/soft.log
// OURS: /multf3.o
// VALUES: f128 1.333333333: 0 failed, done
