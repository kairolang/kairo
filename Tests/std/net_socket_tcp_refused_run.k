// std::net::socket's TCP connect to a closed port (Lib/std/net/socket.k): a
// connect with nothing listening raises ConnectionRefused rather than returning
// a stream. The port is one the OS handed out and the test then closed, so it
// is known free; the original in socket_tests.k hard-coded port 1.

import sys::error::*
import sys::handle
import std::net::socket
import std::net::addr::SocketAddr

fn run() panic(NetError!) -> i32 {
    // take a port, then give it back, so nothing is listening on it
    var l = socket::TcpListener::bind(SocketAddr::any_v4(0), 4)
    const here = l.local_addr()
    if here.port() == 0 { return 10 }

    const dead = SocketAddr::loopback_v4(here.port())
    l.close()

    try {
        var late = socket::TcpStream::connect(dead)
        return 11
    } catch e: ConnectionRefused {
    } catch {
        return 12
    }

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
