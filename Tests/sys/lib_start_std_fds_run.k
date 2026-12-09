// A program started with descriptor 0, 1 or 2 closed finds it open on
// /dev/null by main: a file it opens gets a number above 2, and what it
// prints to stdout never lands in that file. bench/start_syscalls.k counts
// the calls startup makes.

import sys::env
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*

fn check(dir: OsStr) panic(FsError!) -> i32 {
    fs::set_current_dir(dir)
    const name = OsStr::of("out.txt")
    var h = fs::open(
        name,
        fs::OpenOptions { write: true, create: true, truncate: true },
    )

    if h.raw().value <= 2 {
        return 1
    }

    handle::write(handle::stdout(), b"printed\n")
    handle::write(handle::stderr(), b"warned\n")
    handle::close(h)
    if fs::size(name) != 0 {
        return 2
    }

    return 0
}

fn main() -> i32 {
    const dir: OsString? = env::get(OsStr::of("SYS_TEST_DIR"))
    if dir == null {
        return 100
    }

    try {
        return check(dir.as_os_str())
    } catch {
        return 101
    }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe %t.d && mkdir -p %t.d
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: env SYS_TEST_DIR=%t.d %t.exe | %FileCheck --check-prefix=OUT %s
// RUN: env SYS_TEST_DIR=%t.d %t.exe <&- | %FileCheck --check-prefix=OUT %s
// RUN: env SYS_TEST_DIR=%t.d %t.exe >&-
// RUN: env SYS_TEST_DIR=%t.d %t.exe 2>&- | %FileCheck --check-prefix=OUT %s
// RUN: env SYS_TEST_DIR=%t.d %t.exe <&- >&- 2>&-
// OUT: printed
