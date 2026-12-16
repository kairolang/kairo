// f16 and bf16 under Linux without SSE2: --kernel-mode and -fsoft-float on
// x86-64 and -fsoft-float on i686, and f16 alone on i686 with --kernel-mode
// and for a CPU older than the pentium 4. The C library's archive has helpers of the same names
// that return the half in an SSE register, so the link must take ours. The
// hard-float run is the control.

// CHECK: half: 0 failed, done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, sysroot-x86_64-linux-musl, run-x86_64-linux-musl
// REQUIRES: sysroot-i686-linux-musl, run-i686-linux-musl
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %S/../os/inputs/half_program.k --target=x86_64-linux-musl -o %t/hard
// RUN: %t/hard | %FileCheck %s
// RUN: %kairo %S/../os/inputs/half_program.k --target=x86_64-linux-musl --kernel-mode -o %t/kernel
// RUN: %t/kernel | %FileCheck %s
// RUN: %kairo %S/../os/inputs/half_program.k --target=x86_64-linux-musl -fsoft-float -O2 -o %t/soft
// RUN: %t/soft | %FileCheck %s
// RUN: %kairo %S/../os/inputs/half_program.k --target=i686-linux-musl -fsoft-float -o %t/soft32
// RUN: %t/soft32 | %FileCheck %s
// RUN: %kairo %S/../os/inputs/half_program.k -DNO_BF16 --target=i686-linux-musl --kernel-mode -o %t/kernel32
// RUN: %t/kernel32 | %FileCheck %s
// RUN: %kairo %S/../os/inputs/half_program.k -DNO_BF16 --target=i686-linux-musl --mcpu=pentium -O2 -o %t/p5
// RUN: %t/p5 | %FileCheck %s
