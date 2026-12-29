// A file whose FAT entry has no creation date is renamed, keeps its
// modification time, and takes new times. fat_tool.py seeds the volume.

import os::uefi::image as uefi_image
import os::uefi::misc::EfiResetShutdown
import os::uefi::uefibasetype::{
    EFI_HANDLE,
    EFI_STATUS,
    EFI_SUCCESS,
}
import os::uefi::uefispec::EFI_SYSTEM_TABLE
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::OsStr

fn say(const s: string) {
    var line = s.copy()
    line.push_string("\n")
    try {
        handle::write(handle::stdout(), OsStr::of(line).bytes())
    } catch { }
}

fn modified(const path: string) panic(FsError!) -> i64 {
    return fs::metadata(OsStr::of(path), true).modified ?? 0
}

fn mv(const from: string, const to: string) {
    try {
        const before = modified(from)
        fs::rename(OsStr::of(from), OsStr::of(to), false)
        say(f"rename {from} {to}: ok, time kept {modified(to) == before}")
    } catch {
        say(f"rename {from} {to}: failed")
    }
}

fn set(const path: string) {
    try {
        var f = fs::open(OsStr::of(path), fs::OpenOptions { write: true })
        fs::set_times(f.raw(), null, 1000000000000000000)
        handle::close(f)
        say(f"set_times {path}: ok {modified(path) == 1000000000000000000}")
    } catch {
        say(f"set_times {path}: failed")
    }
}

ffi "c" fn efi_main(image: EFI_HANDLE, st: unsafe *EFI_SYSTEM_TABLE) -> EFI_STATUS {
    mv("/A", "/N")
    mv("/B", "/C")
    set("/D")
    say("no date done")
    unsafe {
        st->RuntimeServices->ResetSystem(
            EfiResetShutdown,
            EFI_SUCCESS,
            0,
            &null,
        )
    }

    return EFI_SUCCESS
}

// CHECK:      rename /A /N: ok, time kept true
// CHECK-NEXT: rename /B /C: ok, time kept true
// CHECK-NEXT: set_times /D: ok true
// CHECK-NEXT: no date done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t.sys %t.efi %t.img
// RUN: python3 %S/../../../Scripts/gen.py sys gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s --target=x86_64-unknown-uefi -o %t.efi
// RUN: python3 %S/../legacy_fs/inputs/fat_tool.py mkfs -F 16 -C %t.img 16384
// RUN: python3 %S/../legacy_fs/inputs/fat_tool.py seed %t.img %t.efi A B C D
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --disk %t.img --until "no date done" | %FileCheck %s %}
