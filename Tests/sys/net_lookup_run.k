// Name lookup: "localhost" gives the loopback, each address with the port
// asked for; an IP literal gives itself and no query.

import sys::error::*
import sys::handle
import sys::net
import sys::net::SocketAddr

fn run() panic(NetError!) -> i32 {
    const found = net::lookup("localhost", 8080)
    if found.size() == 0 { return 10 }
    for a in found {
        if a.port() != 8080 { return 11 }
        match a {
            case .V4(const ip, const port) {
                if (ip.bits >> 24) != 127 { return 12 }
            }
            case .V6(const ip, const port, const flow, const scope) {
                if ip.hi != 0 || ip.lo != 1 { return 13 }
            }
        }
    }

    const literal = net::lookup("192.0.2.7", 1)
    if literal.size() != 1 || literal[0].to_string() != "192.0.2.7:1" { return 14 }
    const literal6 = net::lookup("2001:db8::5", 2)
    if literal6.size() != 1 || literal6[0].to_string() != "[2001:db8::5]:2" { return 15 }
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
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: ok
