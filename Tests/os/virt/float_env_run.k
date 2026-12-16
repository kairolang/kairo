// The float environment of a program with no OS on QEMU's virt board is
// IEEE's default at main: the start code clears FPCR on aarch64 and fcsr on
// riscv64 (float_env.h), in the board's runtime start (virt_start.cc) and
// in a --freestanding entry (free_start.c).
// (../legacy/inputs/float_env_program.k, ../legacy/inputs/float_env_probe.c)

// CHECK: float env: default

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-aarch64, qemu-system-riscv64
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %S/../legacy/inputs/float_env_program.k %S/../legacy/inputs/float_env_probe.c --target=aarch64-unknown-none-elf --image=virt -o %t/a64
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t/a64 | %FileCheck %s
// RUN: %kairo %S/../legacy/inputs/float_env_program.k %S/../legacy/inputs/float_env_probe.c --target=aarch64-unknown-none-elf --freestanding --image=virt -o %t/a64f
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t/a64f | %FileCheck %s
// RUN: %kairo %S/../legacy/inputs/float_env_program.k %S/../legacy/inputs/float_env_probe.c --target=riscv64-unknown-none-elf --image=virt -o %t/rv64
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t/rv64 | %FileCheck %s
// RUN: %kairo %S/../legacy/inputs/float_env_program.k %S/../legacy/inputs/float_env_probe.c --target=riscv64-unknown-none-elf --freestanding --image=virt -o %t/rv64f
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t/rv64f | %FileCheck %s
