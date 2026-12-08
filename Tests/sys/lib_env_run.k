// env::get returns a variable's value, an empty value as empty, and null for a
// variable that is not set.

import sys::env
import sys::os_str::*

fn main() -> i32 {
    const set: OsString? = env::get(OsStr::of("SYS_TEST_SET"))
    if set == null { return 1 }
    const b = set.bytes()
    if b.size() != 5 || b[0] != 0x76 || b[4] != 0x65 { return 2 }
    const empty: OsString? = env::get(OsStr::of("SYS_TEST_EMPTY"))
    if empty == null || empty.size() != 0 { return 3 }
    if env::get(OsStr::of("SYS_TEST_ABSENT")) != null { return 4 }
    // a name is matched whole, not by its start
    if env::get(OsStr::of("SYS_TEST_SE")) != null { return 5 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: env -u SYS_TEST_ABSENT -u SYS_TEST_SE SYS_TEST_SET=value SYS_TEST_EMPTY= %t.exe
