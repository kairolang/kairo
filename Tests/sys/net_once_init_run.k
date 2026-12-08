// A `//@ once` value is a global of its own module, set at init priority 300:
// a program global initialized at 401, and one at the default priority, both
// read it already set. sys::net's `ready` is one (Winsock's start on
// Windows; true elsewhere).

import sys::handle
import sys::net

fn read_ready() -> bool {
    return net::ready()
}

@init_priority(401)
static early: bool = read_ready()

static plain: bool = read_ready()

fn main() -> i32 {
    if !early {
        return 1
    }

    if !plain {
        return 2
    }

    try { handle::write(handle::stdout(), b"ok\n") } catch { }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: ok
