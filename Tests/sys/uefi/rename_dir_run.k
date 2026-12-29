// Renaming a directory on UEFI: the new name reaches the firmware with its
// terminator whatever its length. A name of 4, 8 or 12 units made the
// EFI_FILE_INFO end exactly at the name's last unit, so the firmware read
// on into the buffer's neighbour and the directory had neither name. The
// firmware itself refuses to rename a directory with an open file below it
// (EDK2 FatPkg's FatSetFileInfo: EFI_ACCESS_DENIED), which sys passes on as
// PermissionDenied. QEMU's read-write FAT view cannot write back a renamed
// directory (tests/lit-tools/uefi_run.py), so the run uses --scratch.

import os::uefi::image as uefi_image
import os::uefi::misc::EfiResetShutdown
import os::uefi::uefibasetype::{EFI_HANDLE, EFI_STATUS, EFI_SUCCESS}
import os::uefi::uefispec::EFI_SYSTEM_TABLE
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*

fn say(const s: string) {
    var line = s.copy()
    line.push_string("\n")
    try {
        handle::write(handle::stdout(), OsStr::of(line).bytes())
    } catch {
    }
}

// the directory's entries, in the order the firmware lists them
fn names(const dir: string) -> string {
    var line = f"{dir}:"
    try {
        for e in fs::DirReader::open(OsStr::of(dir)) {
            line.push_string(f" {to_string(e.name) ?? "?"}")
        }
    } catch {
        line.push_string(" (failed)")
    }

    return line
}

fn put(const p: string) {
    try {
        var f = fs::open(OsStr::of(p), fs::OpenOptions { write: true, create: true })
        handle::write(f.raw(), OsStr::of("data").bytes())
        handle::close(f)
    } catch {
        say(f"put {p} failed")
    }
}

fn mv(const a: string, const b: string) {
    var outcome = "ok"
    try {
        fs::rename(OsStr::of(a), OsStr::of(b), false)
    } catch e: PermissionDenied {
        outcome = "PermissionDenied"
    } catch {
        outcome = "failed"
    }

    say(f"rename {a} {b}: {outcome}, old {fs::exists(OsStr::of(a))}, new {fs::exists(OsStr::of(b))}")
}

fn check() panic(FsError!) {
    // new names of 2, 3, 4 and 8 units with the root's separator: the last
    // two fill the info buffer to its end
    fs::create_dir(OsStr::of("/a"), 0o777)
    put("/a/f.txt")
    mv("/a", "/b")
    fs::create_dir(OsStr::of("/ab"), 0o777)
    mv("/ab", "/cd")
    fs::create_dir(OsStr::of("/abc"), 0o777)
    mv("/abc", "/def")
    fs::create_dir(OsStr::of("/wq"), 0o777)
    put("/wq/f.txt")
    mv("/wq", "/wq2")
    fs::create_dir(OsStr::of("/wr2"), 0o777)
    mv("/wr2", "/abcdefg")
    say(names("/wq2"))
    say(names("/b"))
    say(f"inside: {fs::exists(OsStr::of("/wq2/f.txt"))}")

    // a directory with an open file below it
    fs::create_dir(OsStr::of("/ws"), 0o777)
    var h = fs::open(OsStr::of("/ws/f.txt"), fs::OpenOptions { write: true, create: true })
    mv("/ws", "/ws2")
    handle::close(h)
    mv("/ws", "/ws2")
}

ffi "c" fn efi_main(image: EFI_HANDLE, st: unsafe *EFI_SYSTEM_TABLE) -> EFI_STATUS {
    try {
        check()
    } catch {
        say("failed")
    }

    say("rename dir done")
    unsafe {
        st->RuntimeServices->ResetSystem(EfiResetShutdown, EFI_SUCCESS, 0, &null)
    }

    return EFI_SUCCESS
}

// CHECK:      rename /a /b: ok, old false, new true
// CHECK-NEXT: rename /ab /cd: ok, old false, new true
// CHECK-NEXT: rename /abc /def: ok, old false, new true
// CHECK-NEXT: rename /wq /wq2: ok, old false, new true
// CHECK-NEXT: rename /wr2 /abcdefg: ok, old false, new true
// CHECK-NEXT: /wq2: f.txt
// CHECK-NEXT: /b: f.txt
// CHECK-NEXT: inside: true
// CHECK-NEXT: rename /ws /ws2: PermissionDenied, old true, new false
// CHECK-NEXT: rename /ws /ws2: ok, old false, new true
// CHECK-NEXT: rename dir done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.sys %t.efi %t.files && mkdir -p %t.files
// RUN: python3 %S/../../../Scripts/gen.py sys gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --files %t.files --scratch --until "rename dir done" | %FileCheck %s %}
