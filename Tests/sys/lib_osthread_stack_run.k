// sys::osthread gives a thread started with Options {} the fixed stack size,
// 8 MiB (mem::STACK_SIZE), whatever the C library's default is (128 KiB on
// musl): the thread recurses through about 6 MiB of frames.

import sys::error::*
import sys::mem
import sys::osthread

var result: u32 = 0

// Each frame holds a 4 KiB buffer that is written before the call and read
// after it, so the recursion cannot become a loop or a tail call.
fn deep(n: u32, buf: *u8) -> u32 {
    var frame: [u8; 4096]
    frame[(n % 4096) as usize] = n as u8
    *buf                       = frame[(n % 4096) as usize]
    if n == 0 {
        return 0
    }

    const r = deep(n - 1, buf)
    return r + frame[(n % 4096) as usize] as u32 + 1
}

fn work(arg: unsafe *void) {
    var b: u8 = 0
    result = deep(1500, &b)
}

fn run() panic(SpawnError!) -> i32 {
    if mem::STACK_SIZE != 8388608 {
        return 1
    }

    var t = unsafe osthread::create(work, &null, osthread::Options {})
    osthread::join(t)
    if result == 0 {
        return 2
    }

    return 0
}

fn main() -> i32 {
    try {
        return run()
    } catch {
        return 100
    }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: %t.exe
