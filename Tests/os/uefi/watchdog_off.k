// The start code of a UEFI image turns the firmware's watchdog off before
// the program runs: os_uefi_enter, which the default entry and the
// --freestanding one both run first, calls BootServices->SetWatchdogTimer
// (slot 0x100 on 64-bit, 140 on i686, reached through the system table's
// BootServices at 96 and 60) with a zero timeout.

fn main() -> i32 { return 0 }

// X86: movq 96(%rdx), %rax
// X86: callq *256(%rax)
// I686: movl 60(%eax), %eax
// I686: calll *140(%eax)
// A64: ldr x8, [x1, #96]
// A64: ldr x8, [x8, #256]
// RV: ld a0, 96(a1)
// RV: ld a4, 256(a0)
// LA: ld.d $a0, $a1, 96
// LA: ld.d $a4, $a0, 256

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-x86_64-uefi
// RUN: %kcc -O2 -S -o - --target=x86_64-unknown-uefi -ffreestanding -I %S/../../../Lib/os/include %S/../../../Lib/os/include/uefi_rt.c | sed -n '/^os_uefi_enter:/,/End function/p' | %FileCheck %s --check-prefix=X86
// RUN: %if sysroot-i686-uefi %{ %kcc -O2 -S -o - --target=i686-unknown-uefi -ffreestanding -I %S/../../../Lib/os/include %S/../../../Lib/os/include/uefi_rt.c | sed -n '/^_os_uefi_enter:/,/End function/p' | %FileCheck %s --check-prefix=I686 %}
// RUN: %if sysroot-aarch64-uefi %{ %kcc -O2 -S -o - --target=aarch64-unknown-uefi -ffreestanding -I %S/../../../Lib/os/include %S/../../../Lib/os/include/uefi_rt.c | sed -n '/^os_uefi_enter:/,/End function/p' | %FileCheck %s --check-prefix=A64 %}
// RUN: %if sysroot-riscv64-uefi %{ %kcc -O2 -S -o - --target=riscv64-unknown-uefi -ffreestanding -I %S/../../../Lib/os/include %S/../../../Lib/os/include/uefi_rt.c | sed -n '/^os_uefi_enter:/,/End function/p' | %FileCheck %s --check-prefix=RV %}
// RUN: %if sysroot-loongarch64-uefi %{ %kcc -O2 -S -o - --target=loongarch64-unknown-uefi -ffreestanding -I %S/../../../Lib/os/include %S/../../../Lib/os/include/uefi_rt.c | sed -n '/^os_uefi_enter:/,/End function/p' | %FileCheck %s --check-prefix=LA %}
