// sys::sync: a wait on a word that already differs returns at once, a wait
// with a timeout and nobody to wake it returns false after the time, and a
// second thread's store and wake_one end a wait with no limit; wake_all
// ends the waits of three threads.

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::libc as posix_libc
    import os::posix::types as posix_types
}
import sys::sync
import sys::time

var word: u32 = 0
var woken: u32 = 0

// waits until the word is no longer 0, then counts itself
fn waiter(arg: unsafe *void) -> unsafe *void {
    while __builtin_atomic_load(const &word, MemoryOrder::Acquire) == 0 {
        sync::wait(const &word, 0, null)
    }

    __builtin_atomic_fetch_add(&woken, 1, MemoryOrder::AcqRel)
    return arg
}

fn start() unsafe -> posix_types::PthreadT {
    var th: posix_types::PthreadT
    posix_libc::pthread_create(&th as unsafe *posix_types::PthreadT, &null, waiter, &null)
    return th
}

fn join(th: posix_types::PthreadT) unsafe {
    var back: unsafe *void = &null
    posix_libc::pthread_join(th, &back as unsafe *unsafe *void)
}

fn main() -> i32 {
    var local: u32 = 7
    if !sync::wait(const &local, 8, null) { return 1 }
    const t0 = time::monotonic_ns()
    if sync::wait(const &local, 7, 20000000) {
        // a wake with no cause may come early; only an early false is wrong
        if time::monotonic_ns() - t0 > 20000000 { return 2 }
    } else if time::monotonic_ns() - t0 < 20000000 {
        return 3
    }

    // nobody waits: a wake is no error
    sync::wake_one(const &local)
    sync::wake_all(const &local)

    const one = unsafe start()
    time::sleep_ns(10000000)
    __builtin_atomic_store(&word, 1, MemoryOrder::Release)
    sync::wake_one(const &word)
    unsafe join(one)
    if __builtin_atomic_load(const &woken, MemoryOrder::Acquire) != 1 { return 4 }

    __builtin_atomic_store(&word, 0, MemoryOrder::Release)
    const a = unsafe start()
    const b = unsafe start()
    const c = unsafe start()
    time::sleep_ns(10000000)
    __builtin_atomic_store(&word, 1, MemoryOrder::Release)
    sync::wake_all(const &word)
    unsafe join(a)
    unsafe join(b)
    unsafe join(c)
    if __builtin_atomic_load(const &woken, MemoryOrder::Acquire) != 4 { return 5 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: %t.exe
