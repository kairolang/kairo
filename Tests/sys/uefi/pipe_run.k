// The pipe stand-in of the targets with no OS, run on UEFI: a ring buffer
// between two handles of one program. Bytes written come out of the read
// end in order; a read of an empty pipe whose write end is open, and a
// write to a full one, raise the would-block error at once and never wait;
// once the write end is closed an empty pipe reads as its end; a write to
// a pipe whose read end is closed raises BrokenPipe.

import os::uefi::misc::EfiResetShutdown
import os::uefi::uefibasetype::{EFI_HANDLE, EFI_STATUS, EFI_SUCCESS}
import os::uefi::uefispec::EFI_SYSTEM_TABLE
import sys::cold
import sys::error::*
import sys::handle
import sys::os_str::*
import sys::pipe

fn say(const s: string) {
    var line = s.copy()
    line.push_string("\n")
    try {
        handle::write(handle::stdout(), OsStr::of(line).bytes())
    } catch {
    }
}

fn check() panic(FsError!, SpawnError!) {
    var p = pipe::create(false)
    say(f"wrote {handle::write(p.write.raw(), OsStr::of("abc").bytes())}")
    var buf: [u8; 8]
    var view: [u8;] = buf[0..8]
    const n = handle::read(p.read.raw(), &view)
    say(f"read {n}: {string::from_utf8(view[0..n]) ?? "?"}")
    try {
        handle::read(p.read.raw(), &view)
        say("empty read: no error")
    } catch e: IoError {
        say(f"empty read: would block {cold::would_block(e.code)}")
    }

    var big = [u8]::with_size(5000)
    say(f"a big write took {handle::write(p.write.raw(), big)}")
    try {
        handle::write(p.write.raw(), big)
        say("full write: no error")
    } catch e: IoError {
        say(f"full write: would block {cold::would_block(e.code)}")
    }

    var w = p.write
    handle::close(w)
    var total: usize = 0
    var chunk = [u8]::with_size(1000)
    var part: [u8;] = chunk
    loop {
        const got = handle::read(p.read.raw(), &part)
        if got == 0 {
            break
        }
        total += got
    }
    say(f"drained {total}, then the end")

    var q = pipe::create(true)
    var r = q.read
    handle::close(r)
    try {
        handle::write(q.write.raw(), OsStr::of("x").bytes())
        say("write to a closed reader: no error")
    } catch e: IoError {
        say(f"write to a closed reader: BrokenPipe {e.kind == ErrorKind::BrokenPipe}")
    }
}

ffi "c" fn efi_main(image: EFI_HANDLE, st: unsafe *EFI_SYSTEM_TABLE) -> EFI_STATUS {
    try {
        check()
        say("pipe done")
    } catch {
        say("failed")
    }
    unsafe {
        st->RuntimeServices->ResetSystem(EfiResetShutdown, EFI_SUCCESS, 0, &null)
    }
    return EFI_SUCCESS
}

// CHECK: wrote 3
// CHECK-NEXT: read 3: abc
// CHECK-NEXT: empty read: would block true
// CHECK-NEXT: a big write took 4096
// CHECK-NEXT: full write: would block true
// CHECK-NEXT: drained 4096, then the end
// CHECK-NEXT: write to a closed reader: BrokenPipe true
// CHECK-NEXT: pipe done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi | %FileCheck %s %}
