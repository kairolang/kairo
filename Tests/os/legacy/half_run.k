// f16 and bf16 on x86 with no SSE2, booted by QEMU's Multiboot loader:
// --kernel-mode on x86-64, -fsoft-float on i686, and f16 alone on i686 with
// --kernel-mode and on an i586, whose floats are x87's. Arithmetic, comparison and
// every conversion give the bits they give where the CPU has registers for
// them (../inputs/half_program.k).

// CHECK: half: 0 failed, done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %S/../inputs/half_program.k --kernel-mode --target=x86_64-unknown-none-elf --image=multiboot2 -o %t/x64.elf
// RUN: python3 %S/inputs/qemu_kernel.py %t/x64.elf --x86_64 --until "done" | %FileCheck %s
// RUN: %kairo %S/../inputs/half_program.k --kernel-mode -O2 --target=x86_64-unknown-none-elf --image=multiboot2 -o %t/x64o.elf
// RUN: python3 %S/inputs/qemu_kernel.py %t/x64o.elf --x86_64 --until "done" | %FileCheck %s
// RUN: %kairo %S/../inputs/half_program.k -DNO_BF16 --kernel-mode --target=i686-unknown-none-elf --image=multiboot2 -o %t/x86.elf
// RUN: python3 %S/inputs/qemu_kernel.py %t/x86.elf --until "done" | %FileCheck %s
// RUN: %kairo %S/../inputs/half_program.k -DNO_BF16 --mcpu=i586 -O2 --target=i686-unknown-none-elf --image=multiboot2 -o %t/i586.elf
// RUN: python3 %S/inputs/qemu_kernel.py %t/i586.elf --until "done" | %FileCheck %s
// RUN: %kairo %S/../inputs/half_program.k -fsoft-float --target=i686-unknown-none-elf --image=multiboot2 -o %t/soft32.elf
// RUN: python3 %S/inputs/qemu_kernel.py %t/soft32.elf --until "done" | %FileCheck %s
