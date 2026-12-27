// A file opened with `append` takes every write at its end, and `write_at` is
// one of them (macOS and WASI preview 2 write at the offset instead): the
// offset is not used, and the handle's position stays. Without
// `append` it writes at the offset. The program names no directory, so the same
// source runs on a hosted system, on WASI, under UEFI and on a legacy BIOS.

import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::tty

fn say(text: [const u8;]) {
    try {
        tty::write_text(handle::stdout(), text)
    } catch { }
}

fn ok(step: [const u8;], good: bool) {
    say(step)
    say(if good => b" ok\n" else => b" FAILED\n")
}

fn holds(name: OsStr, want: [const u8;]) panic(FsError!) -> bool {
    var h           = fs::open(name, fs::OpenOptions {})
    var b: [u8; 32]
    var n: usize    = 0
    while n < 32 {
        var   s:  [u8;] = b[n..32]
        const got       = handle::read(h.raw(), &s)
        if got == 0 {
            break
        }

        n += got
    }

    var have: [const u8;] = b[0..n]
    return have == want
}

fn steps() panic(FsError!) {
    const name = OsStr::of("append.txt")
    {
        var h = fs::open(
            name,
            fs::OpenOptions { write: true, create: true, truncate: true },
        )

        handle::write(h.raw(), b"0123456789")
    }

    {
        var h = fs::open(name, fs::OpenOptions { append: true })
        fs::seek(h.raw(), 3, fs::Whence::Start)
        ok(b"count", handle::write_at(h.raw(), b"AB", 0) == 2)
        ok(b"position", fs::seek(h.raw(), 0, fs::Whence::Current) == 3)
        // past what a FAT file can hold: the offset is not even looked at
        ok(b"far", handle::write_at(h.raw(), b"C", 5 << 30) == 1)
    }

    ok(b"appended", holds(name, b"0123456789ABC"))
    {
        var h = fs::open(name, fs::OpenOptions { write: true })
        handle::write_at(h.raw(), b"cd", 0)
    }

    ok(b"at offset", holds(name, b"cd23456789ABC"))
}

fn main() -> i32 {
    try {
        steps()
    } catch {
        say(b"raised\n")
    }

    say(b"append done\n")
    return 0
}

// CHECK:      count ok
// CHECK-NEXT: position ok
// CHECK-NEXT: far ok
// CHECK-NEXT: appended ok
// CHECK-NEXT: at offset ok
// CHECK-NEXT: append done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.dir %t.exe && mkdir %t.dir
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: (cd %t.dir && %t.exe) | %FileCheck %s
// RUN: %if sysroot-x86_64-linux-gnu && run-x86_64-linux-gnu %{ rm -rf %t.dir %t.exe && mkdir %t.dir && %kairo --sys-dir %t.sys --target=x86_64-linux-gnu %s -o %t.exe && (cd %t.dir && %t.exe) | %FileCheck %s %}
