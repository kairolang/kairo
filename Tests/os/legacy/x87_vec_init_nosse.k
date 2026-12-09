// The os runtime's thread switch in a build without SSE (--kernel-mode
// takes SSE away, not x87): the vector state's form is chosen on the
// machine, CR0 then CPUID, so the x87 state is kept. Checked on the
// runtime's own code as --kernel-mode compiles it for i686 (no SSE, the
// i686 SSE2 default included); the run of two x87 threads under
// --kernel-mode is threads_x87_kernel_run.k.

// CHECK-LABEL: <os_vec_init>:
// CHECK: %cr0
// CHECK: cpuid

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, llvm-objdump
// RUN: rm -f %t.o
// RUN: %kcc --target=i686-unknown-none-elf -Xkairo --kernel-mode -ffreestanding -O0 -D__KAIRO_SYSTEM_STATIC_HEAP__ -isystem %S/../../../Lib/os/include/nolibc -I %S/../../../Lib -I %S/../../../Lib/rt/mimalloc/include -c %S/../../../Lib/os/include/thread_rt.c -o %t.o
// RUN: %objdump -d --no-show-raw-insn --disassemble-symbols=os_vec_init %t.o | %FileCheck %s
