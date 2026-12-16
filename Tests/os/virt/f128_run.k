// f128 on aarch64 and riscv64 with no OS, booted on QEMU's virt board: its
// arithmetic, comparison and conversions link, with compiler-rt's helpers
// compiled into the runtime, and give the bits they give under an OS
// (../inputs/f128_program.k).

// CHECK: f128 1.333333333: 0 failed, done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-aarch64, qemu-system-riscv64
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %S/../inputs/f128_program.k --target=aarch64-unknown-none-elf --image=virt -o %t/a64
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t/a64 | %FileCheck %s
// RUN: %kairo %S/../inputs/f128_program.k --target=riscv64-unknown-none-elf --image=virt -o %t/rv64
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t/rv64 | %FileCheck %s
