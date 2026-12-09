// sys::env::set sets, replaces and removes a variable that get then reads,
// and four threads setting and reading at once each see a whole value:
// every env function takes the one lock.

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::libc as posix_libc
    import os::posix::types as posix_types
}
eval if defined!(_WIN32) {
    import sys::osthread
}
import sys::env
import sys::error::*
import sys::os_str::*

// a value of 1 to 64 bytes, all the same letter
fn value(n: usize) -> OsString {
    var b: [u8]
    for var i: usize = 0; i <= n % 64; ++i {
        b.push(0x61 + (n % 26) as u8)
    }

    return OsString::from_bytes(b)
}

var torn: i32 = 0

fn worker(arg: unsafe *void) -> unsafe *void {
    for var i: usize = 0; i < 2000; ++i {
        try {
            const v = value(i)
            unsafe env::set(OsStr::of("SYS_ENV_SHARED"), v.as_os_str())
        } catch {
            torn = 1
        }

        const got: OsString? = env::get(OsStr::of("SYS_ENV_SHARED"))
        if got != null {
            const b = got.bytes()
            for c in b {
                if c != b[0] { torn = 1 }
            }
        }
    }

    return arg
}

fn check() panic(SpawnError!) -> i32 {
    const name = OsStr::of("SYS_ENV_SET")
    if env::get(name) != null { return 1 }
    unsafe env::set(name, OsStr::of("one"))
    const a: OsString? = env::get(name)
    if a == null || a.size() != 3 { return 2 }
    unsafe env::set(name, OsStr::of(""))
    const b: OsString? = env::get(name)
    if b == null || b.size() != 0 { return 3 }
    unsafe env::set(name, null)
    if env::get(name) != null { return 4 }
    // removing a name that is not set is no error
    unsafe env::set(name, null)
    try {
        unsafe env::set(OsStr::of("A=B"), OsStr::of("x"))
        return 5
    } catch e: IoError {
    }
    return 0
}

eval if defined!(_WIN32) {
    // no pthreads: sys::osthread starts the workers
    fn worker_win(arg: unsafe *void) {
        worker(arg)
    }

    fn threads() unsafe -> i32 {
        var a = try osthread::create(worker_win, &null, osthread::Options {}) catch => crash!()
        var b = try osthread::create(worker_win, &null, osthread::Options {}) catch => crash!()
        var c = try osthread::create(worker_win, &null, osthread::Options {}) catch => crash!()
        var d = try osthread::create(worker_win, &null, osthread::Options {}) catch => crash!()
        osthread::join(a)
        osthread::join(b)
        osthread::join(c)
        osthread::join(d)
        if torn != 0 { return 11 }
        return 0
    }
} else {
fn threads() unsafe -> i32 {
    var th: [posix_types::PthreadT; 4]
    for var i: usize = 0; i < 4; ++i {
        if posix_libc::pthread_create(&th[i] as unsafe *posix_types::PthreadT, &null, worker, &null) != 0 { return 10 }
    }

    for var i: usize = 0; i < 4; ++i {
        var back: unsafe *void = &null
        posix_libc::pthread_join(th[i], &back as unsafe *unsafe *void)
    }

    if torn != 0 { return 11 }
    return 0
}
}

fn main() -> i32 {
    try {
        const r = check()
        if r != 0 { return r }
    } catch {
        return 100
    }

    return unsafe threads()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: env -u SYS_ENV_SET %t.exe
