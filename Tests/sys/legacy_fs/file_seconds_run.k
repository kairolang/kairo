// A FAT file time keeps its seconds: set_times writes them in steps of two,
// and metadata reads the same time back

import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::tty

fn say(const s: string) {
    var line = s.copy()
    line.push_string("\n")
    try {
        tty::write_text(handle::stdout(), line.bytes())
    } catch { }
}

// 2001-09-09 01:46:40 UTC, and the last even second of its day
fn round_trip(secs: i64) panic(FsError!) {
    var f = fs::open(
        OsStr::of("/t.txt"),
        fs::OpenOptions { write: true, create: true },
    )

    fs::set_times(f.raw(), null, secs * 1000000000)
    handle::close(f)
    say(
        f"{secs}: {fs::metadata(OsStr::of("/t.txt"), true).modified / 1000000000}",
    )
}

fn main() -> i32 {
    try {
        round_trip(1000000000)
        round_trip(1000079998)
    } catch {
        say("error")
    }

    say("file seconds done")
    return 0
}

// CHECK:      1000000000: 1000000000
// CHECK-NEXT: 1000079998: 1000079998
// CHECK-NEXT: file seconds done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.elf %t.v16 %t.d16
// RUN: python3 %S/../../../Scripts/gen.py sys gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: %mkfs_fat -F 16 -C %t.v16 16384
// RUN: %fat_tool disk %t.d16 --part %t.v16@2048:active
// RUN: %fat_tool kernel %t.elf %t.d16 --until "file seconds done" --timeout 120 | %FileCheck %s
