// sys::time on riscv64 UEFI with no set_counter_hz: the time CSR has no
// register that gives its rate, so the start code reads the device tree the
// firmware passes as a configuration table (timebase-frequency of /cpus) and
// hands it to the clock before main.

import os::uefi::misc::EfiResetShutdown
import os::uefi::uefibasetype::{EFI_HANDLE, EFI_STATUS, EFI_SUCCESS}
import os::uefi::uefispec::EFI_SYSTEM_TABLE
import sys::error::*
import sys::handle
import sys::os_str::*
import sys::standin::clock
import sys::time
import sys::tty

fn say(const s: string) {
    var line = s.copy()
    line.push_string("\n")
    try {
        tty::write_text(handle::stdout(), OsStr::of(line).bytes())
    } catch {
    }
}

ffi "c" fn efi_main(image: EFI_HANDLE, st: unsafe *EFI_SYSTEM_TABLE) -> EFI_STATUS {
    // QEMU's virt machine runs the time CSR at 10 MHz
    say(f"rate: {clock::counter_rate()}")
    const t0 = time::monotonic_ns()
    time::sleep_ns(2000000)
    say(f"time: slept {time::monotonic_ns() - t0 >= 2000000}")
    say("clock done")
    unsafe {
        st->RuntimeServices->ResetSystem(EfiResetShutdown, EFI_SUCCESS, 0, &null)
    }
    return EFI_SUCCESS
}

// CHECK: rate: 10000000
// CHECK-NEXT: time: slept true
// CHECK-NEXT: clock done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-riscv64-uefi
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s --target=riscv64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-riscv64 %{ %uefi_run riscv64 %t.efi | %FileCheck %s %}
