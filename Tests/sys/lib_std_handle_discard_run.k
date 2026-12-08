// A write to a standard handle that is closed takes every byte and drops
// it, so a program started with stdout or stderr closed still runs. A
// write to a handle that is not open and is no standard handle still
// stops the program.

import sys::env
import sys::error::*
import sys::handle
import sys::os_str::*

fn main() -> i32 {
    try {
        if env::get(OsStr::of("SYS_TEST_BAD")) != null {
            handle::write(handle::RawHandle { value: 77 }, b"x")
            return 3
        }

        if handle::write(handle::stdout(), b"dropped\n") != 8 { return 1 }
        if handle::write(handle::stderr(), b"dropped too\n") != 12 { return 2 }
    } catch {
        return 100
    }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: env -u SYS_TEST_BAD %t.exe 1>&- 2>&-
// RUN: env SYS_TEST_BAD=1 not --crash %t.exe 2>&1 | %FileCheck %s
// CHECK: sys: a call was given a handle that is not open
