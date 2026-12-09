// An aarch64 and a riscv64 program with the prelude and no OS, built
// without --freestanding, booted on QEMU's virt board (inputs/virt_program.k).
// The start code gives the heap the device tree's memory above the image,
// so a vector far larger than the static buffer fits, and runs the static
// constructors. The text goes out through crash!, which the runtime writes
// to the UART before it powers the board off; returning from main powers
// it off with main's status, which riscv64's test device hands to QEMU.

// CHECK: hello from kairo: 100000 items, last 299997; static data is ready
// RET: status 7
// OOB: index 250 is out of bounds for length 1
// TRAP: kairo: illegal instruction (SIGILL)

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-aarch64, qemu-system-riscv64
// RUN: rm -f %t.a64 %t.rv64 %t.rv64ret %t.a64oob %t.rv64trap %t.a64trap
// RUN: %kairo %S/inputs/virt_program.k --target=aarch64-unknown-none-elf --image=virt -o %t.a64
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.a64 | %FileCheck %s
// RUN: %kairo %S/inputs/virt_program.k --target=riscv64-unknown-none-elf --image=virt -o %t.rv64
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t.rv64 | %FileCheck %s
// RUN: %kairo %S/inputs/virt_program.k -DRET --target=riscv64-unknown-none-elf --image=virt -o %t.rv64ret
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t.rv64ret | %FileCheck %s --check-prefix=RET
// RUN: %kairo %S/inputs/virt_program.k -DOOB --target=aarch64-unknown-none-elf --image=virt -o %t.a64oob
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.a64oob | %FileCheck %s --check-prefix=OOB
// RUN: %kairo %S/inputs/virt_program.k -DTRAP --target=aarch64-unknown-none-elf --image=virt -o %t.a64trap
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.a64trap | %FileCheck %s --check-prefix=TRAP
// RUN: %kairo %S/inputs/virt_program.k -DTRAP --target=riscv64-unknown-none-elf --image=virt -o %t.rv64trap
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t.rv64trap | %FileCheck %s --check-prefix=TRAP
