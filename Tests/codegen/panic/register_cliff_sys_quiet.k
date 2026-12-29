// A correct program that uses sys::fs builds without a message: sys has panic
// results too wide for two registers (`metadata`), and the optimiser reports
// nothing about an imported library's code.
import std::io
import sys::fs
import sys::os_str::OsStr

fn main() -> i32 {
    var name = "no-such-file"
    try {
        var f = fs::open(OsStr::of(name), fs::OpenOptions { read: true })
        io::println("opened")
    } catch {
        io::println("not opened")
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.sys %t.exe
// RUN: python3 %S/../../../Scripts/gen.py sys gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// QUIET-NOT: {{.}}
// RUN: %t.exe | %FileCheck %s
// CHECK: not opened
