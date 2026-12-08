// Keyboard input on UEFI through ConIn's ReadKeyStroke: a cooked read
// echoes the keys, lets Backspace take one back and ends at Enter with
// "\n"; a raw read gives the keys as typed, Enter as "\r" and the cursor
// keys as escape sequences. The keys are typed on the serial port, which
// the firmware reads as the console's keyboard.

import os::uefi::misc::EfiResetShutdown
import os::uefi::uefibasetype::{EFI_HANDLE, EFI_STATUS, EFI_SUCCESS}
import os::uefi::uefispec::EFI_SYSTEM_TABLE
import sys::handle
import sys::tty

fn put(text: [const u8;]) {
    try {
        tty::write_text(handle::stdout(), text)
    } catch {
    }
}

// each byte of `b` in hexadecimal, space-separated
fn put_hex(b: [const u8;]) {
    const digits = b"0123456789abcdef"
    var cell: [u8; 3] = [0, 0, 0x20]
    for c in b {
        cell[0] = digits[(c >> 4) as usize]
        cell[1] = digits[(c & 15) as usize]
        put(cell[0..3])
    }
}

ffi "c" fn efi_main(image: EFI_HANDLE, st: unsafe *EFI_SYSTEM_TABLE) -> EFI_STATUS {
    var buf: [u8; 32]
    var view: [u8;] = buf[0..32]
    try {
        put(b"cooked> ")
        const n = handle::read(handle::stdin(), &view)
        put(b"[")
        put_hex(view[0..n])
        put(b"]\n")

        var m = tty::enter_raw(handle::stdin())
        put(b"raw> ")
        var got: usize = 0
        while got < 5 {
            var rest: [u8;] = buf[got..32]
            got += handle::read(handle::stdin(), &rest)
        }
        tty::restore(handle::stdin(), m)
        put(b"[")
        put_hex(buf[0..got])
        put(b"]\n")
    } catch {
        put(b"failed\n")
    }
    put(b"input done\n")
    unsafe {
        st->RuntimeServices->ResetSystem(EfiResetShutdown, EFI_SUCCESS, 0, &null)
    }
    return EFI_SUCCESS
}

// The cooked line: "a", "b" taken back, "c", Enter.
// CHECK: cooked> ab
// CHECK: [61 63 0a ]
// Raw: "x", Enter, then the up arrow as ESC [ A.
// CHECK-NEXT: raw> [78 0d 1b 5b 41 ]
// CHECK-NEXT: input done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --send "cooked> " 'ab\x7fc\r' --send "raw> " 'x\r\x1b[A' --until "input done" | %FileCheck %s %}
