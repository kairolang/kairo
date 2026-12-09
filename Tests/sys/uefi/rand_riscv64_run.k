// sys::rand on riscv64 UEFI under QEMU. The firmware's RNG protocol is the
// only source: Zkr's seed CSR is not usable from S-mode unless the firmware
// delegates it, so there is no CPU path. With a virtio-rng device two runs
// give different bytes; without one the call raises Unsupported, a
// machine state. inputs/rand_program.k has the program.

// FW: firmware rng: true
// FW-NEXT: cpu source: false
// FW-NEXT: rand: {{[0-9a-f]+}} differ true nonzero true
// FW-NEXT: rand done
// NONE: firmware rng: false
// NONE-NEXT: cpu source: false
// NONE-NEXT: rand: unsupported

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-riscv64-uefi
// RUN: rm -rf %t.sys %t.efi %t.1 %t.2 %t.r1 %t.r2
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/rand_program.k --target=riscv64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-riscv64 %{ %uefi_run riscv64 %t.efi --until "rand done" "--qemu=-device virtio-rng-pci" > %t.1 %}
// RUN: %if uefi-run-riscv64 %{ %FileCheck %s --check-prefix=FW < %t.1 %}
// RUN: %if uefi-run-riscv64 %{ %uefi_run riscv64 %t.efi --until "rand done" "--qemu=-device virtio-rng-pci" > %t.2 %}
// RUN: %if uefi-run-riscv64 %{ grep '^rand: ' %t.1 > %t.r1 %}
// RUN: %if uefi-run-riscv64 %{ grep '^rand: ' %t.2 > %t.r2 %}
// RUN: %if uefi-run-riscv64 %{ not diff %t.r1 %t.r2 %}
// RUN: %if uefi-run-riscv64 %{ %uefi_run riscv64 %t.efi --until "rand done" | %FileCheck %s --check-prefix=NONE %}
