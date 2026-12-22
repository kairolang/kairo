// A program with no OS on QEMU's virt board whose main takes argc, argv and
// envp: there is no command line, so the start code passes 0 and two null
// pointers. (../legacy/inputs/main_args_program.k)

// CHECK: argc=0 argv null=true envp null=true, done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-aarch64, qemu-system-riscv64
// RUN: rm -f %t.a64 %t.rv64
// RUN: %kairo %S/../legacy/inputs/main_args_program.k --target=aarch64-unknown-none-elf --image=virt -o %t.a64
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.a64 | %FileCheck %s
// RUN: %kairo %S/../legacy/inputs/main_args_program.k --target=riscv64-unknown-none-elf --image=virt -o %t.rv64
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t.rv64 | %FileCheck %s
