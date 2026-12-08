// sys::osthread starts two threads that each add to a shared counter and
// record their own thread id, then joins both: every add is seen after the
// joins, each thread's id differs from the caller's and from the other's,
// a stack size below the minimum is raised to it, and a detached thread
// runs to its end on its own.

import sys::error::*
import sys::osthread
import sys::sync

var counter: u32 = 0
var ids: [u64; 3]
var detached_done: u32 = 0

priv eval ADDS: u32 = 100000

fn work(arg: unsafe *void) {
    const slot = unsafe (arg as usize)
    ids[slot] = osthread::current_id()
    osthread::set_name(b"sys-osthread-test-worker")
    for var i: u32 = 0; i < ADDS; ++i {
        __builtin_atomic_fetch_add(&counter, 1, MemoryOrder::Relaxed)
        if i % 1000 == 0 { osthread::yield_now() }
    }
}

fn last(arg: unsafe *void) {
    __builtin_atomic_store(&detached_done, 1, MemoryOrder::Release)
    sync::wake_all(const &detached_done)
}

fn run() panic(SpawnError!) -> i32 {
    ids[0] = osthread::current_id()
    var a = unsafe osthread::create(work, unsafe (1 as usize as unsafe *void), osthread::Options {})
    var b = unsafe osthread::create(work, unsafe (2 as usize as unsafe *void), osthread::Options { stack_size: 1 })
    osthread::join(a)
    osthread::join(b)
    if __builtin_atomic_load(const &counter, MemoryOrder::Relaxed) != 2 * ADDS { return 1 }
    if ids[1] == 0 || ids[2] == 0 { return 2 }
    if ids[1] == ids[0] || ids[2] == ids[0] || ids[1] == ids[2] { return 3 }
    if osthread::min_stack() < 4096 { return 4 }

    var d = unsafe osthread::create(last, &null, osthread::Options { stack_size: osthread::min_stack() })
    osthread::detach(d)
    while __builtin_atomic_load(const &detached_done, MemoryOrder::Acquire) == 0 {
        sync::wait(const &detached_done, 0, null)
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
