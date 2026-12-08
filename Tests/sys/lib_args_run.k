// sys::args reads the arguments the program was started with from the OS, with no
// help from main: their count, each one's bytes, and null past the end.

import sys::args
import sys::os_str::*

// Whether argument `i` is there and is exactly `text`.
fn is_arg(i: usize, text: [const u8;]) -> bool {
    const a: OsStr? = args::get(i)
    if a == null { return false }
    const b = a.bytes()
    if b.size() != text.size() { return false }
    for var k: usize = 0; k < b.size(); ++k {
        if b[k] != text[k] { return false }
    }
    return true
}

fn main() -> i32 {
    if args::count() != 4 { return 1 }
    if !is_arg(1, b"first") { return 2 }
    if !is_arg(2, b"two words") { return 3 }
    if !is_arg(3, b"") { return 4 }
    if args::get(4) != null { return 5 }
    const self_path: OsStr? = args::get(0)
    if self_path == null || self_path.size() == 0 { return 6 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: %t.exe first "two words" ""
