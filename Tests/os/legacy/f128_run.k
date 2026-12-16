// f128 where there is no OS, in 32-bit and 64-bit code booted by QEMU's
// Multiboot loader: the type exists as on any other target, and its
// arithmetic, comparison and conversions link, with compiler-rt's helpers
// compiled into the runtime, and give the bits they give under an OS
// (../inputs/f128_program.k). --kernel-mode on x86-64 takes the same helpers
// in their soft-float form; hosted, the C library's archive has only the
// other form, whose operands come in SSE registers.

// CHECK: f128 1.333333333: 0 failed, done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %S/../inputs/f128_program.k --target=i686-unknown-none-elf --image=multiboot2 -o %t/x86.elf
// RUN: python3 %S/inputs/qemu_kernel.py %t/x86.elf --until "done" | %FileCheck %s
// RUN: %kairo %S/../inputs/f128_program.k -DWITH_F80 --target=x86_64-unknown-none-elf --image=multiboot2 -o %t/x64.elf
// RUN: python3 %S/inputs/qemu_kernel.py %t/x64.elf --x86_64 --until "done" | %FileCheck %s
// RUN: %kairo %S/../inputs/f128_program.k -DWITH_F80 --freestanding -O2 --target=x86_64-unknown-none-elf --image=multiboot2 -o %t/free.elf
// RUN: python3 %S/inputs/qemu_kernel.py %t/free.elf --x86_64 --until "done" | %FileCheck %s
// RUN: %kairo %S/../inputs/f128_program.k -DNO_F16 --kernel-mode --target=x86_64-unknown-none-elf --image=multiboot2 -o %t/soft.elf
// RUN: python3 %S/inputs/qemu_kernel.py %t/soft.elf --x86_64 --until "done" | %FileCheck %s
// and without SSE2, where an f128 travels in memory
// RUN: %kairo %S/../inputs/f128_program.k -DNO_F16 --mcpu=i586 --target=i686-unknown-none-elf --image=multiboot2 -o %t/i586.elf
// RUN: python3 %S/inputs/qemu_kernel.py %t/i586.elf --until "done" | %FileCheck %s
