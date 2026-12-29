// sys::tty on UEFI: text goes out through ConOut's OutputString as UCS-2
// with "\n" as "\r\n", which the firmware also sends to the serial port
// the test reads; the window size is QueryMode's for ConOut's mode; the
// standard handles are terminals and nothing else is; raw mode is taken
// and given back, and refused for a handle that is no console.

import os::uefi::misc::EfiResetShutdown
import os::uefi::uefibasetype::{EFI_HANDLE, EFI_STATUS, EFI_SUCCESS}
import os::uefi::uefispec::EFI_SYSTEM_TABLE
import sys::error::*
import sys::handle
import sys::os_str::*
import sys::tty

fn say(const s: string) {
    var line = s.copy()
    line.push_string("\n")
    try {
        tty::write_text(handle::stdout(), OsStr::of(line).bytes())
    } catch {
    }
}

fn check() panic(FsError!) {
    say(f"terminals: out {tty::is_terminal(handle::stdout())}, err {tty::is_terminal(handle::stderr())}, other {tty::is_terminal(handle::RawHandle { value: 9 })}")
    const s? = tty::size(handle::stdout())
    if s != null {
        say(f"size {s.cols}x{s.rows}")
    }

    const m = tty::enter_raw(handle::stdin())
    tty::restore(handle::stdin(), m)
    tty::enable_vt(handle::stdout())
    say("raw mode taken and given back")
    try {
        tty::enter_raw(handle::RawHandle { value: 9 })
        say("raw mode on a non-console: no error")
    } catch e: IoError {
        say(f"raw mode on a non-console: InvalidInput {e.kind == ErrorKind::InvalidInput}")
    }

    const n = tty::write_text(handle::stderr(), OsStr::of("to stderr\n").bytes())
    say(f"stderr took {n}")
}

ffi "c" fn efi_main(image: EFI_HANDLE, st: unsafe *EFI_SYSTEM_TABLE) -> EFI_STATUS {
    try {
        check()
        say("tty done")
    } catch {
        say("failed")
    }
    unsafe {
        st->RuntimeServices->ResetSystem(EfiResetShutdown, EFI_SUCCESS, 0, &null)
    }
    return EFI_SUCCESS
}

// CHECK: terminals: out true, err true, other false
// CHECK-NEXT: size {{[1-9][0-9]*}}x{{[1-9][0-9]*}}
// CHECK-NEXT: raw mode taken and given back
// CHECK-NEXT: raw mode on a non-console: InvalidInput true
// CHECK-NEXT: to stderr
// CHECK-NEXT: stderr took 10
// CHECK-NEXT: tty done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/gen.py sys gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi | %FileCheck %s %}
