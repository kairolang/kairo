// The float environment of a UEFI application is IEEE's default at efi_main,
// whatever the firmware left: the os layer's start code sets it first
// (float_env.h; IA-32 firmware hands over a 53-bit x87 control word, aarch64's
// FPCR has no reset value), with the heap and under --freestanding alike.
// (../legacy/inputs/float_env_program.k, ../legacy/inputs/float_env_probe.c)

// CHECK: float env: default

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi || sysroot-aarch64-uefi || sysroot-riscv64-uefi || sysroot-loongarch64-uefi
// RUN: rm -f %t.*.efi
// RUN: %if sysroot-x86_64-uefi %{ %kairo %S/../legacy/inputs/float_env_program.k %S/../legacy/inputs/float_env_probe.c --target=x86_64-unknown-uefi -o %t.x64.efi %}
// RUN: %if sysroot-x86_64-uefi && uefi-run-x86_64 %{ %uefi_run x86_64 %t.x64.efi --until "default" --timeout 60 | %FileCheck %s %}
// RUN: %if sysroot-x86_64-uefi %{ %kairo %S/../legacy/inputs/float_env_program.k %S/../legacy/inputs/float_env_probe.c --freestanding --target=x86_64-unknown-uefi -o %t.x64f.efi %}
// RUN: %if sysroot-x86_64-uefi && uefi-run-x86_64 %{ %uefi_run x86_64 %t.x64f.efi --until "default" --timeout 60 | %FileCheck %s %}
// RUN: %if sysroot-aarch64-uefi %{ %kairo %S/../legacy/inputs/float_env_program.k %S/../legacy/inputs/float_env_probe.c --target=aarch64-unknown-uefi -o %t.aa64.efi %}
// RUN: %if sysroot-aarch64-uefi && uefi-run-aarch64 %{ %uefi_run aarch64 %t.aa64.efi --until "default" --timeout 60 | %FileCheck %s %}
// RUN: %if sysroot-aarch64-uefi %{ %kairo %S/../legacy/inputs/float_env_program.k %S/../legacy/inputs/float_env_probe.c --freestanding --target=aarch64-unknown-uefi -o %t.aa64f.efi %}
// RUN: %if sysroot-aarch64-uefi && uefi-run-aarch64 %{ %uefi_run aarch64 %t.aa64f.efi --until "default" --timeout 60 | %FileCheck %s %}
// RUN: %if sysroot-riscv64-uefi %{ %kairo %S/../legacy/inputs/float_env_program.k %S/../legacy/inputs/float_env_probe.c --target=riscv64-unknown-uefi -o %t.rv64.efi %}
// RUN: %if sysroot-riscv64-uefi && uefi-run-riscv64 %{ %uefi_run riscv64 %t.rv64.efi --until "default" --timeout 60 | %FileCheck %s %}
// RUN: %if sysroot-riscv64-uefi %{ %kairo %S/../legacy/inputs/float_env_program.k %S/../legacy/inputs/float_env_probe.c --freestanding --target=riscv64-unknown-uefi -o %t.rv64f.efi %}
// RUN: %if sysroot-riscv64-uefi && uefi-run-riscv64 %{ %uefi_run riscv64 %t.rv64f.efi --until "default" --timeout 60 | %FileCheck %s %}
// RUN: %if sysroot-loongarch64-uefi %{ %kairo %S/../legacy/inputs/float_env_program.k %S/../legacy/inputs/float_env_probe.c --freestanding --target=loongarch64-unknown-uefi -o %t.la64f.efi %}
// RUN: %if sysroot-loongarch64-uefi && uefi-run-loongarch64 %{ %uefi_run loongarch64 %t.la64f.efi --until "default" --timeout 60 | %FileCheck %s %}
