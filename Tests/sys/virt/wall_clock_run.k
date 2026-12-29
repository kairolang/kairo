// A bare board has no clock sys reads: the date is not known until the
// program states it, and the counter carries it on from there.
// (../legacy/inputs/wall_clock.k)

// CHECK:      date: right
// CHECK-NEXT: goes on: true
// CHECK-NEXT: wall_ns: true
// CHECK-NEXT: at -300: right
// CHECK-NEXT: at 60: right
// CHECK-NEXT: wall clock done

// NONE:      date: not known
// NONE-NEXT: at -300: not known
// NONE-NEXT: at 60: not known
// NONE-NEXT: wall clock done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-aarch64, qemu-system-riscv64
// RUN: rm -rf %t.sys %t.a64 %t.rv64 %t.none
// RUN: python3 %S/../../../Scripts/gen.py sys gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/wall_clock.k -DSTATED --target=aarch64-unknown-none-elf --image=virt -o %t.a64
// RUN: python3 %S/../../os/virt/inputs/qemu_virt.py aarch64 %t.a64 | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/wall_clock.k -DSTATED --target=riscv64-unknown-none-elf --image=virt -o %t.rv64
// RUN: python3 %S/../../os/virt/inputs/qemu_virt.py riscv64 %t.rv64 | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/wall_clock.k --target=aarch64-unknown-none-elf --image=virt -o %t.none
// RUN: python3 %S/../../os/virt/inputs/qemu_virt.py aarch64 %t.none | %FileCheck %s --check-prefix=NONE
