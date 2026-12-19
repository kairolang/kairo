// A thread overruns its 64 KiB stack in a program with a @handler(crash) on
// QEMU's virt board with no firmware, aarch64 and riscv64: the canary under
// the stack is found damaged at the thread's next switch, and the handler
// runs on the runtime's crash stack with the overflow's message and the exit
// status 128 + SIGSEGV, then powers the board off. On one core and on two.
// (../legacy/inputs/overflow_handler_program.k)

// CHECK-NOT: overflow: not reached
// CHECK: overflow handler: kairo: stack overflow on thread 2 code 139
// CHECK: status 0

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-aarch64, qemu-system-riscv64, shell
// RUN: rm -rf %t.sys %t.a64.elf %t.rv64.elf
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/overflow_handler_program.k %S/../uefi/inputs/canary_smp.c -DVIRT --target=aarch64-unknown-none-elf --image=virt -o %t.a64.elf
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.a64.elf --smp 1 --timeout 120 | %FileCheck %s
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.a64.elf --smp 2 --timeout 120 | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/overflow_handler_program.k %S/../uefi/inputs/canary_smp.c -DVIRT --target=riscv64-unknown-none-elf --image=virt -o %t.rv64.elf
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t.rv64.elf --smp 1 --timeout 120 | %FileCheck %s
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t.rv64.elf --smp 2 --timeout 120 | %FileCheck %s
