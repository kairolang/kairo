// std::net::socket's TCP read timeout (Lib/std/net/socket.k): a read on a
// connected stream whose peer sends nothing raises TimedOut once the deadline
// set by set_read_timeout passes, instead of waiting for data that is not
// coming.
//
// set_read_timeout takes nanoseconds, so 50 ms is 50000000; the original in
// socket_tests.k passed a Duration, which std does not have. No server thread
// sleeps here either: the accepted stream simply never writes.

import sys::error::*
import sys::handle
import std::net::socket
import std::net::addr::SocketAddr

fn run() panic(NetError!) -> i32 {
    var l = socket::TcpListener::bind(SocketAddr::any_v4(0), 4)
    const here = l.local_addr()
    if here.port() == 0 { return 10 }

    const dial = SocketAddr::loopback_v4(here.port())
    var client = socket::TcpStream::connect(dial)

    var (server, peer) = l.accept()
    var srv = move(server)

    client.set_read_timeout(50000000)

    var storage: [u8; 64]
    var buf: [u8;] = storage[0..64]
    try {
        client.read(&buf)
        return 11
    } catch e: TimedOut {
    } catch {
        return 12
    }

    srv.close()
    client.close()
    l.close()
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
