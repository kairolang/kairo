// sys::osthread, sys::sync and sys::time type-check on every target whose
// os layer has the scheduler (UEFI x86_64, aarch64, riscv64; x86 with no
// OS), and osthread is a compile error with its reason where the scheduler
// has no switch routine yet (16-bit x86 code).

import sys::error::*
import sys::osthread
import sys::sync
import sys::time

var word: u32 = 0

fn entry(arg: unsafe *void) {
    sync::wake_all(const &word)
}

fn use_all() panic(SpawnError!) {
    var t = unsafe osthread::create(
        entry,
        &null,
        osthread::Options { stack_size: osthread::min_stack() },
    )

    osthread::set_name(b"worker")
    osthread::yield_now()
    sync::wait(const &word, 0, 1000)
    time::sleep_ns(1)
    if osthread::current_id() == 0 {
        osthread::detach(t)
    } else {
        osthread::join(t)
    }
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
// CODE16: osthread does not exist here yet: the no-OS scheduler has no switch routine for 16-bit x86 code

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-elf %s 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-none-elf %s 2>&1 | %FileCheck --allow-empty %s
// RUN: %if sysroot-x86_64-uefi %{ %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-uefi %s 2>&1 | %FileCheck --allow-empty %s %}
// RUN: %if sysroot-aarch64-uefi %{ %kairo --type-check-only --sys-dir %t.sys --target aarch64-unknown-uefi %s 2>&1 | %FileCheck --allow-empty %s %}
// RUN: %if sysroot-riscv64-uefi %{ %kairo --type-check-only --sys-dir %t.sys --target riscv64-unknown-uefi %s 2>&1 | %FileCheck --allow-empty %s %}
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target i686-unknown-none-code16 %s 2>&1 || true; } | %FileCheck %s --check-prefix=CODE16
