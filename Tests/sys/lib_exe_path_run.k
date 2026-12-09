// sys::process::exe_path is the real path of the program on every POSIX
// target: started through a symbolic link, with a ".." in the way, it names
// the file itself, as canonicalize does. macOS asks the dyld for the path the
// program was started by and resolves it with realpath; the others get the
// real path from the kernel.

import sys::error::*
import sys::fs
import sys::os_str::*
import sys::process

fn same(a: [const u8;], b: [const u8;]) -> bool {
    if a.size() != b.size() {
        return false
    }

    for var i: usize = 0; i < a.size(); ++i {
        if a[i] != b[i] {
            return false
        }
    }

    return true
}

fn check() panic(SpawnError!, FsError!) -> i32 {
    const me   = process::exe_path()
    const real = fs::canonicalize(me.as_os_str())
    if !same(me.bytes(), real.bytes()) {
        return 1
    }

    // a link name never comes back
    if same(me.bytes(), b"link") {
        return 2
    }

    return 0
}

fn main() -> i32 {
    try {
        return check()
    } catch {
        return 101
    }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe %t.link %t.dir && mkdir %t.dir
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: ln -s %t.exe %t.link
// RUN: %t.link
// RUN: ln -s %t.dir %t.dir/up
// RUN: cp %t.exe %t.dir/prog
// RUN: %t.dir/up/prog
// RUN: mkdir %t.dir/sub
// RUN: %t.dir/sub/../prog
