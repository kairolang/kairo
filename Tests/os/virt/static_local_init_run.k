// ../legacy/static_local_init_run.k on QEMU's virt board, aarch64 and
// riscv64, with the os layer and with --freestanding.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-aarch64, qemu-system-riscv64
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %S/../legacy/static_local_init_run.k --target=aarch64-unknown-none-elf --image=virt -o %t/a64
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t/a64 | %FileCheck %S/../legacy/static_local_init_run.k
// RUN: %kairo %S/../legacy/static_local_init_run.k --target=aarch64-unknown-none-elf --freestanding --image=virt -o %t/a64f
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t/a64f | %FileCheck %S/../legacy/static_local_init_run.k
// RUN: %kairo %S/../legacy/static_local_init_run.k --target=riscv64-unknown-none-elf --image=virt -o %t/rv64
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t/rv64 | %FileCheck %S/../legacy/static_local_init_run.k
// RUN: %kairo %S/../legacy/static_local_init_run.k --target=riscv64-unknown-none-elf --freestanding --image=virt -o %t/rv64f
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t/rv64f | %FileCheck %S/../legacy/static_local_init_run.k
