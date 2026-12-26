// The link calls of sys::fs raise NotFound for an empty path, where there are
// links. An empty target is one too.

import std::io
import sys::error::*
import sys::fs
import sys::os_str::OsStr

priv fn call(i: i32) panic(FsError!) {
    const e = OsStr::of("")
    match i {
        case 0 {
            fs::hard_link(e, OsStr::of("h"))
        } case 1 {
            fs::hard_link(OsStr::of("x"), e)
        } case 2 {
            fs::symlink(e, OsStr::of("s"), false)
        } case 3 {
            fs::symlink(OsStr::of("x"), e, false)
        } default {
            fs::read_link(e)
        }
    }
}

fn main() -> i32 {
    var wrong: i32 = 0
    for i in 0..5 {
        try {
            call(i)
            io::println(f"{i}: succeeded")
            wrong += 1
        } catch e: NotFound { } catch {
            io::println(f"{i}: another error")
            wrong += 1
        }
    }

    io::println(f"empty link path: {wrong} wrong")
    return wrong
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.dir %t.exe && mkdir %t.dir && touch %t.dir/x
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: cd %t.dir && %t.exe | %FileCheck %s
// CHECK: empty link path: 0 wrong
