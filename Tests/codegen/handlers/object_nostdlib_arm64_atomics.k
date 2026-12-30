// A link without the default libraries has no libgcc and no compiler-rt, so the
// runtime files that join it call none of their helpers for atomics on arm64.
// The link names what it lacks: functions of the C library alone

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-aarch64-freebsd
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf 'int kairo_rt_signal(void);\nvoid kairo_rt_index_fail(void);\nint use(void) { kairo_rt_index_fail(); return kairo_rt_signal(); }\n' > %t.d/u.c
// RUN: cd %t.d && %kcc --target=aarch64-unknown-freebsd -static -nostdlib -Wl,-e,use -Wl,--warn-unresolved-symbols u.c -o u.exe > out.txt 2>&1
// RUN: %FileCheck %s --input-file=%t.d/out.txt --implicit-check-not=__aarch64_
// CHECK: undefined symbol: sigaction
