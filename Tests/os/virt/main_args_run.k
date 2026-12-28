// A program with no OS on QEMU's virt board whose main takes argc, argv and
// envp: with no command line the start code passes argument 0
// alone and a null envp. (../legacy/inputs/main_args_program.k)

// CHECK: argc=1 argv null=false envp null=true, done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-aarch64, qemu-system-riscv64
// RUN: rm -f %t.a64 %t.rv64
// RUN: %kairo %S/../legacy/inputs/main_args_program.k --target=aarch64-unknown-none-elf --image=virt -o %t.a64
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.a64 | %FileCheck %s
// RUN: %kairo %S/../legacy/inputs/main_args_program.k --target=riscv64-unknown-none-elf --image=virt -o %t.rv64
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t.rv64 | %FileCheck %s
