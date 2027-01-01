// std::net::socket's `ready` (Lib/std/net/socket.k): the one run-time question
// the module asks, answered true on a host with a network stack. Split out of
// socket_tests.k so the cheapest check stands on its own: it binds nothing and
// needs no loopback traffic.

import sys::error::*
import sys::handle
import std::net::socket

fn run() -> i32 {
    if !socket::ready() { return 10 }

    return 0
}

fn main() -> i32 {
    try {
        const r = run()
        if r == 0 {
            handle::write(handle::stdout(), b"ok\n")
        }

        return r
    } catch {
        return 99
    }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe
// RUN: python3 %S/../../Scripts/gen.py sys gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: ok
