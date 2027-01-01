// std::net::socket's TCP echo round trip (Lib/std/net/socket.k): a listener on
// 127.0.0.1 port 0, a client connected to the port the OS chose, the message it
// sends read back by the accepted stream, echoed, and read again by the client,
// then the write side shut down so the server reads 0, and both ends closed
// with close reporting rather than a drop swallowing it.
//
// One thread: the listen backlog completes the handshake, so connect returns
// before accept runs. The original in socket_tests.k spawned a server thread;
// std has no thread module, and none is needed on the loopback.

import sys::error::*
import sys::handle
import std::net::socket
import std::net::addr::SocketAddr
import std::net::socket::Shutdown

fn run() panic(NetError!) -> i32 {
    var l = socket::TcpListener::bind(SocketAddr::any_v4(0), 4)
    const here = l.local_addr()
    if here.port() == 0 { return 10 }

    const dial = SocketAddr::loopback_v4(here.port())
    var client = socket::TcpStream::connect(dial)

    var (server, peer) = l.accept()
    var srv = move(server)
    if peer.port() == 0 { return 11 }

    client.write_all(b"ping")

    var storage: [u8; 256]
    var buf: [u8;] = storage[0..256]
    const got = srv.read(&buf)
    if got != 4 { return 12 }
    if storage[0] != 0x70 || storage[1] != 0x69 { return 13 }
    if storage[2] != 0x6e || storage[3] != 0x67 { return 14 }

    srv.write_all(storage[0..got])

    var back_store: [u8; 256]
    var back: [u8;] = back_store[0..256]
    const echoed = client.read(&back)
    if echoed != 4 { return 15 }
    if back_store[0] != 0x70 || back_store[3] != 0x67 { return 16 }

    // the write side goes, so the far end reads 0 instead of waiting
    client.shutdown(Shutdown::Write)
    if srv.read(&buf) != 0 { return 17 }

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
