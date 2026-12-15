// A 16-bit BIOS program reads the keyboard while a thread prints: the
// read polls int 16h between sleeps, so the BIOS stays free for the
// thread's int 10h and the timer keeps switching. The keys are typed only
// once the thread has finished printing; a read that waited in the BIOS
// would hold the thread back for good.

import sys::handle
import sys::osthread
import sys::time
import sys::tty

fn put(text: [const u8;]) {
    try {
        tty::write_text(handle::stdout(), text)
    } catch {
    }
}

fn worker(arg: unsafe *void) {
    for var i: u32 = 0; i < 5; ++i {
        time::sleep_ns(100000000)
        put(b"tick\n")
    }

    put(b"worker done\n")
}

fn main() -> i32 {
    var buf: [u8; 16]
    var view: [u8;] = buf[0..16]
    try {
        var t = unsafe osthread::create(worker, &null, osthread::Options {})
        put(b"key> ")
        const n = handle::read(handle::stdin(), &view)
        osthread::join(t)
        put(b"[")
        put(view[0..n])
        put(b"]\n")
    } catch {
        put(b"failed\n")
    }

    put(b"input done\n")
    return 0
}

// CHECK: key>
// CHECK-COUNT-5: tick
// CHECK: worker done
// CHECK: ok
// CHECK: [ok
// CHECK: input done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.s1 %t.s2
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo %S/../../os/legacy/inputs/stage1_big.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo --sys-dir %t.sys %s --target=i686-unknown-none-code16 -Oz --image=flat -o %t.s2
// RUN: %qemu_boot %t.disk %t.s1 %t.s2@1 --send "worker done" 'ok\r' --until "input done" --timeout 40 | %FileCheck %s
