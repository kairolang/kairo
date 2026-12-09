// sys::rand on x86_64 UEFI under QEMU, at the default CPU (qemu64: no RDRAND
// and no RDSEED), which the build's baseline does not have either. With a
// virtio-rng device the firmware's RNG protocol is the source; two runs give
// different bytes. With neither the device nor a CPU source the call raises
// Unsupported (the machine's state, not the build's). After ExitBootServices
// the firmware's protocol is not called even when it exists, and the CPU
// source answers where the CPU has one (-cpu max has RDRAND and RDSEED).
// inputs/rand_program.k has the program.

// FW: firmware rng: true
// FW-NEXT: cpu source: false
// FW-NEXT: rand: {{[0-9a-f]+}} differ true nonzero true
// FW-NEXT: rand done
// NONE: firmware rng: false
// NONE-NEXT: cpu source: false
// NONE-NEXT: rand: unsupported
// CPU: after exit_boot_services: rand: {{[0-9a-f]+}} differ true nonzero true
// GATE: after exit_boot_services: rand: unsupported

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.sys %t.efi %t.ebs.efi %t.1 %t.2 %t.r1 %t.r2
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/rand_program.k --target=x86_64-unknown-uefi -o %t.efi
// RUN: %kairo --sys-dir %t.sys %S/inputs/rand_program.k -DEBS --target=x86_64-unknown-uefi -o %t.ebs.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "rand done" "--qemu=-device virtio-rng-pci" > %t.1 %}
// RUN: %if uefi-run-x86_64 %{ %FileCheck %s --check-prefix=FW < %t.1 %}
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "rand done" "--qemu=-device virtio-rng-pci" > %t.2 %}
// RUN: %if uefi-run-x86_64 %{ grep '^rand: ' %t.1 > %t.r1 %}
// RUN: %if uefi-run-x86_64 %{ grep '^rand: ' %t.2 > %t.r2 %}
// RUN: %if uefi-run-x86_64 %{ not diff %t.r1 %t.r2 %}
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "rand done" | %FileCheck %s --check-prefix=NONE %}
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.ebs.efi --until "after exit_boot_services: rand" "--qemu=-cpu max" | %FileCheck %s --check-prefix=CPU %}
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.ebs.efi --until "after exit_boot_services: rand" "--qemu=-device virtio-rng-pci" | %FileCheck %s --check-prefix=GATE %}
