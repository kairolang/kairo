// A hosted program's runtime arrays take the stack through the OS layer's
// stack-limit hook, with no hook of its own: frames of 128 KiB arrays take
// the stack until the 8 MiB stack budget is spent and the heap after that,
// on the main thread and on a sys::osthread thread, and the deep end never
// faults.

import std::io
import sys::error::*
import sys::osthread

var on_stack: u32 = 0
var on_heap:  u32 = 0

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

fn dive(depth: u32, n: usize) -> u64 {
    var here: u64     = depth
    var a:    [u8; n]
    var pa            = unsafe (&a[0] as unsafe *u8) as usize
    var ph            = unsafe (&here as unsafe *u64) as usize
    var d             = if (pa > ph) => (pa - ph) else => ph - pa
    if d < (1 << 20) {
        on_stack += 1
    } else {
        on_heap += 1
    }

    a[0]     = depth as u8
    a[n - 1] = depth as u8
    if depth == 0 {
        return a[0]
    }

    return dive(depth - 1, n) + a[n - 1] + here
}

fn report(who: string) {
    on_stack = 0
    on_heap  = 0
    var sum = dive(99, len_of(128 << 10))
    io::println(f"{who}: {on_stack} stack {on_heap} heap {sum > 0}")
}

fn work(arg: unsafe *void) {
    report("thread")
}

fn run() panic(SpawnError!) -> i32 {
    report("main")
    var t = unsafe osthread::create(work, &null, osthread::Options {})
    osthread::join(t)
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
// About 63 of the 100 frames fit: 8 MiB less the 64 KiB margin, 128 KiB and
// a frame each.
// CHECK: main: {{5[6-9]|6[0-4]}} stack {{3[6-9]|4[0-4]}} heap true
// CHECK: thread: {{5[6-9]|6[0-4]}} stack {{3[6-9]|4[0-4]}} heap true
// REQUIRES: shell, host-linux, sysroot-x86_64-linux-musl, sysroot-x86_64-linux-gnu, run-x86_64-linux-musl, run-x86_64-linux-gnu
// RUN: rm -rf %t.sys %t.musl %t.gnu
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys --target=x86_64-linux-musl %s -o %t.musl
// RUN: %t.musl | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys --target=x86_64-linux-gnu %s -o %t.gnu
// RUN: %t.gnu | %FileCheck %s
