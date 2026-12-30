// main's argv and sys::args on QEMU's virt boards: the device tree's
// /chosen/bootargs split by GRUB's rule behind an empty argument 0, also
// under --freestanding; argument 0 alone without -append.
// (../inputs/args_words.k)

// CHECK: argv 7: <> <one> <two three> <> <caf\xc3\xa9> <a b> <"q>
// CHECK-SAME: | ends in null: true
// CHECK-SAME: | args 7: <> <one> <two three> <> <caf\xc3\xa9> <a b> <"q> | done
// ALONE: argv 1: <> | ends in null: true | args 1: <> | done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-aarch64, qemu-system-riscv64
// RUN: rm -f %t.a64 %t.rv64 %t.free
// RUN: %kairo %S/../inputs/args_words.k --target=aarch64-unknown-none-elf --image=virt -o %t.a64
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.a64 --append 'one "two three" "" café a\ b \"q' | %FileCheck %s
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.a64 | %FileCheck %s --check-prefix=ALONE
// RUN: %kairo %S/../inputs/args_words.k --target=riscv64-unknown-none-elf --image=virt -o %t.rv64
// RUN: python3 %S/inputs/qemu_virt.py riscv64 %t.rv64 --append 'one "two three" "" café a\ b \"q' | %FileCheck %s
// RUN: %kairo %S/../inputs/args_words.k --target=aarch64-unknown-none-elf --freestanding --image=virt -o %t.free
// RUN: python3 %S/inputs/qemu_virt.py aarch64 %t.free --append 'one "two three" "" café a\ b \"q' | %FileCheck %s
