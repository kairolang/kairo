// Thread globals in a --freestanding program on QEMU's virt board: the
// entry, os_free_start (free_start.c), gives the main thread its block where
// the driver reserved it and points TPIDR_EL0 (aarch64) or tp (riscv64) at
// it before the static constructors run; main's status powers the board
// off. (../legacy/inputs/tls_free_program.k)

// CHECK: tls free: 42 84
// CHECK: status 0

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-aarch64, qemu-system-riscv64
// RUN: rm -f %t.a64 %t.rv64
// RUN: %kairo %S/../legacy/inputs/tls_free_program.k --target=aarch64-unknown-none-elf --freestanding --image=virt -o %t.a64
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.a64 | %FileCheck %s
// RUN: %kairo %S/../legacy/inputs/tls_free_program.k --target=riscv64-unknown-none-elf --freestanding --image=virt -o %t.rv64
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t.rv64 | %FileCheck %s
