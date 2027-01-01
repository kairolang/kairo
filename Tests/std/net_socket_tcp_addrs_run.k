// std::net::socket's TCP addresses and TCP_NODELAY (Lib/std/net/socket.k): a
// connected client seeing the listener's port through peer_addr, its own
// loopback address and a non-zero port through local_addr, and set_nodelay
// readable back through nodelay.
//
// The original in socket_tests.k asserted local_addr().ip() == "127.0.0.1";
// SocketAddr offers is_loopback() for that, so the check is spelled that way.

import sys::error::*
import sys::handle
import std::net::socket
import std::net::addr::SocketAddr

fn run() panic(NetError!) -> i32 {
    var l = socket::TcpListener::bind(SocketAddr::any_v4(0), 4)
    const here = l.local_addr()
    if here.port() == 0 { return 10 }
    if !here.is_unspecified() { return 11 }

    const dial = SocketAddr::loopback_v4(here.port())
    var client = socket::TcpStream::connect(dial)

    var (server, peer) = l.accept()
    var srv = move(server)

    const remote = client.peer_addr()
    if remote.port() != here.port() { return 12 }
    if !remote.is_loopback() { return 13 }

    const mine = client.local_addr()
    if mine.port() == 0 { return 14 }
    if !mine.is_loopback() { return 15 }

    // the accepted end sees the client's address as its peer
    if peer.to_string() != mine.to_string() { return 16 }
    if srv.peer_addr().to_string() != mine.to_string() { return 17 }

    client.set_nodelay(true)
    if !client.nodelay() { return 18 }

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
