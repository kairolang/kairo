// sys::signal type-checks on every target with no OS whose os layer supplies the runtime
// (UEFI, x86 and the aarch64 and riscv64 virt boards, 16-bit BIOS code included): number, ignore,
// reset, raise, and a Watch with its read end and wait. Where a signal cannot exist (WASI) the module
// fails the build with its reason.

import sys::error::*
import sys::signal
import sys::signal::Signal

fn use_all() panic(SpawnError!, FsError!) {
    const n? = signal::number(Signal::Interrupt)
    signal::ignore(Signal::User1)
    signal::reset(Signal::User1)
    var w = signal::Watch::create([Signal::Interrupt, Signal::Child])
    signal::raise(Signal::Interrupt)
    const h = w.read_end()
    const s = w.wait()
}

fn main() -> i32 {
    try {
        use_all()
    } catch {
        return 1
    }

    return 0
}

// CHECK-NOT: error
// WASI: signal does not exist on wasi: WASI delivers no signals

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-elf %s 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-none-elf %s 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-code16 %s 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target aarch64-unknown-none-elf %s 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target riscv64-unknown-none-elf %s 2>&1 | %FileCheck --allow-empty %s
// RUN: %if sysroot-x86_64-uefi %{ %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-uefi %s 2>&1 | %FileCheck --allow-empty %s %}
// RUN: %if sysroot-aarch64-uefi %{ %kairo --type-check-only --sys-dir %t.sys --target aarch64-unknown-uefi %s 2>&1 | %FileCheck --allow-empty %s %}
// RUN: %if sysroot-riscv64-uefi %{ %kairo --type-check-only --sys-dir %t.sys --target riscv64-unknown-uefi %s 2>&1 | %FileCheck --allow-empty %s %}
// RUN: %if sysroot-wasm32-wasi %{ { %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasi %s || true; } 2>&1 | %FileCheck --check-prefix=WASI %s %}
