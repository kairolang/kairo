// The flags ksys compiles musl with: asynchronous unwind tables on every arch.
// On 32-bit Arm a table names libunwind's personality routine, so every compile
// there includes a header that makes the reference weak; no other arch gets it.
//
// The musl tree is two files beside the fixture share, and kcc is a script that
// records its arguments and the header it is told to include.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: ksys, shell, host-linux
// RUN: rm -rf %t && mkdir -p %t/bin
// RUN: ln %ksys %t/bin/ksys 2>/dev/null || cp %ksys %t/bin/ksys
// RUN: python3 %S/inputs/build_musl_flags.py %S/inputs/share %t
// RUN: %ksys --print-runtimes-revision > %t/share/runtimes/REVISION
// RUN: echo 'env LD_LIBRARY_PATH="$(dirname %ksys)/../lib" KAIRO_SYSROOT_CACHE=%t/cache "$@"' > %t/run.sh
//
// RUN: sh %t/run.sh %t/bin/ksys --share %t/share -j 1 build armv7-linux-musl --libc-only --out %t/arm
// RUN: grep -E 'src/string/strlen.c|crt/crt1.c' %t/kcc.log | %FileCheck %s --check-prefix=ARM
// ARM:      -fasynchronous-unwind-tables {{.*}}-include {{[^ ]*}}/unwind_weak.h {{.*}}/crt/crt1.c
// ARM-NEXT: -fasynchronous-unwind-tables {{.*}}-include {{[^ ]*}}/unwind_weak.h {{.*}}/src/string/strlen.c
// RUN: %FileCheck %s --check-prefix=WEAK < %t/included
// WEAK-DAG: __asm__(".weak __aeabi_unwind_cpp_pr0");
// WEAK-DAG: __asm__(".weak __aeabi_unwind_cpp_pr1");
//
// RUN: rm %t/kcc.log
// RUN: sh %t/run.sh %t/bin/ksys --share %t/share -j 1 build x86_64-linux-musl --libc-only --out %t/x86
// RUN: grep -E 'src/string/strlen.c|crt/crt1.c' %t/kcc.log | %FileCheck %s --check-prefix=X86
// X86:      -fasynchronous-unwind-tables {{.*}}/crt/crt1.c
// X86-NEXT: -fasynchronous-unwind-tables {{.*}}/src/string/strlen.c
// RUN: not grep unwind_weak %t/kcc.log
