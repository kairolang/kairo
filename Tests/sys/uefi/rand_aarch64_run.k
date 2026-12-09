// sys::rand on aarch64 UEFI under QEMU, at the default CPU (no FEAT_RNG). With
// a virtio-rng device the firmware's RNG protocol is the source; with
// neither device nor CPU source the call raises Unsupported. A CPU that has
// FEAT_RNG (-cpu max) is found by sys::cpu from the ID registers at run
// time, and its RNDR gives words. inputs/rand_program.k has the program.

// FW: firmware rng: true
// FW-NEXT: cpu source: false
// FW-NEXT: rand: {{[0-9a-f]+}} differ true nonzero true
// FW-NEXT: rand done
// NONE: firmware rng: false
// NONE-NEXT: cpu source: false
// NONE-NEXT: rand: unsupported
// CPU: cpu word: true
// MAX: cpu source: true
// MAX-NEXT: rand: {{[0-9a-f]+}} differ true nonzero true

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-aarch64-uefi
// RUN: rm -rf %t.sys %t.efi %t.cpu.efi %t.1 %t.2 %t.r1 %t.r2
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/rand_program.k --target=aarch64-unknown-uefi -o %t.efi
// RUN: %kairo --sys-dir %t.sys %S/inputs/rand_program.k -DCPUWORD --target=aarch64-unknown-uefi -o %t.cpu.efi
// RUN: %if uefi-run-aarch64 %{ %uefi_run aarch64 %t.efi --until "rand done" "--qemu=-device virtio-rng-pci" > %t.1 %}
// RUN: %if uefi-run-aarch64 %{ %FileCheck %s --check-prefix=FW < %t.1 %}
// RUN: %if uefi-run-aarch64 %{ %uefi_run aarch64 %t.efi --until "rand done" "--qemu=-device virtio-rng-pci" > %t.2 %}
// RUN: %if uefi-run-aarch64 %{ grep '^rand: ' %t.1 > %t.r1 %}
// RUN: %if uefi-run-aarch64 %{ grep '^rand: ' %t.2 > %t.r2 %}
// RUN: %if uefi-run-aarch64 %{ not diff %t.r1 %t.r2 %}
// RUN: %if uefi-run-aarch64 %{ %uefi_run aarch64 %t.efi --until "rand done" | %FileCheck %s --check-prefix=NONE %}
// RUN: %if uefi-run-aarch64 %{ %uefi_run aarch64 %t.cpu.efi --until "rand done" "--qemu=-cpu max" | %FileCheck %s --check-prefix=CPU %}
// RUN: %if uefi-run-aarch64 %{ %uefi_run aarch64 %t.efi --until "rand done" "--qemu=-cpu max" | %FileCheck %s --check-prefix=MAX %}
