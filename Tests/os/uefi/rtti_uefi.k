// A class with a virtual method links on every UEFI target with no flag and
// carries its run-time type information: the firmware has no libc++abi, so
// the os layer supplies the class type_info objects and __dynamic_cast. The
// program dispatches virtually and downcasts through single, multiple and
// virtual inheritance; it runs where QEMU and the arch's firmware are
// installed, and is only linked elsewhere.

// CHECK: noise 2 3
// CHECK-NEXT: dog is a Dog: yes
// CHECK-NEXT: cat is a Dog: no
// CHECK-NEXT: Right of a Both is a Both: yes
// CHECK-NEXT: plain Right is a Both: no
// CHECK-NEXT: Root of a Diamond is a Diamond: yes
// CHECK-NEXT: plain Root is a Diamond: no
// CHECK-NEXT: LeftV of a Diamond is a Diamond: yes

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, sysroot-i686-uefi, sysroot-aarch64-uefi, sysroot-riscv64-uefi, sysroot-loongarch64-uefi
// RUN: rm -f %t.x64 %t.a64 %t.rv64 %t.i686 %t.la64 %t.free
// RUN: %kairo %S/inputs/rtti_program.k --target=x86_64-unknown-uefi -o %t.x64
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.x64 | %FileCheck %s %}
// RUN: %kairo %S/inputs/rtti_program.k --target=aarch64-unknown-uefi -o %t.a64
// RUN: %if uefi-run-aarch64 %{ %uefi_run aarch64 %t.a64 | %FileCheck %s %}
// RUN: %kairo %S/inputs/rtti_program.k --target=riscv64-unknown-uefi -o %t.rv64
// RUN: %if uefi-run-riscv64 %{ %uefi_run riscv64 %t.rv64 | %FileCheck %s %}
// RUN: %kairo %S/inputs/rtti_program.k --target=i686-unknown-uefi -o %t.i686
// RUN: %kairo %S/inputs/rtti_program.k --target=loongarch64-unknown-uefi -o %t.la64
// RUN: %kairo %S/inputs/rtti_program.k --target=x86_64-unknown-uefi --freestanding -o %t.free
