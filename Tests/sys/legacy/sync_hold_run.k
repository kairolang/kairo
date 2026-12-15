// sync's lock in 16-bit code (i8086-class code on a 386 in real mode): the
// kept current directory is read and replaced under a sync::Hold, so a 16-bit
// program that asks for it takes and drops the lock through the compare and
// exchange the other tiers use. The FAT driver's volume lock is the same
// call; the driver itself is too big for a 16-bit image.

import sys::fs
import sys::handle
import sys::os_str::*
import sys::tty

fn say(text: [const u8;]) {
    try {
        tty::write_text(handle::stdout(), text)
    } catch { }
}

fn main() -> i32 {
    say(b"sync hold: ")
    try {
        var d = fs::current_dir()
        say(d.bytes())
        var e = fs::current_dir()
        say(b" and again ")
        say(e.bytes())
        say(b"\n")
    } catch {
        say(b"failed\n")
    }

    say(b"sync hold done\n")
    return 0
}

// CHECK:      sync hold: / and again /
// CHECK-NEXT: sync hold done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.s1 %t.s2
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo %S/inputs/stage1.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo --sys-dir %t.sys %s --target=i686-unknown-none-code16 -Oz --image=flat -o %t.s2
// RUN: %qemu_boot %t.disk %t.s1 %t.s2@1 --until "sync hold done" | %FileCheck %s
