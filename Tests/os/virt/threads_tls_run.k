// sys::osthread on QEMU's virt board, aarch64 and riscv64: a `thread` global
// per thread. Three threads start from its initial value and add to it, the
// main thread's stays its own. (../legacy/inputs/threads_program.k)

// CHECK: threads tls: 1701 1702 1703, main 1

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-aarch64, qemu-system-riscv64, shell
// RUN: rm -rf %t.sys %t.a64 %t.rv64
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DTLS --target=aarch64-unknown-none-elf --image=virt -o %t.a64
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.a64 --timeout 120 | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/threads_program.k -DTLS --target=riscv64-unknown-none-elf --image=virt -o %t.rv64
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t.rv64 --timeout 120 | %FileCheck %s
