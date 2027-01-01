// std::net::socket's UDP send and receive (Lib/std/net/socket.k): two sockets
// on 127.0.0.1 port 0, a message sent with send_to and read with recv_from
// giving the sender's address back, then connect fixing a default peer on each
// so send and read carry no address, and a consuming close on both.

import sys::error::*
import sys::handle
import std::net::socket
import std::net::addr::SocketAddr

fn run() panic(NetError!) -> i32 {
    var a = socket::UdpSocket::bind(SocketAddr::any_v4(0))
    var b = socket::UdpSocket::bind(SocketAddr::any_v4(0))

    const a_at = SocketAddr::loopback_v4(a.local_addr().port())
    const b_at = SocketAddr::loopback_v4(b.local_addr().port())
    if a_at.port() == 0 || b_at.port() == 0 { return 10 }

    // unconnected: send_to names the peer, recv_from reports it
    if a.send_to(b"hello", b_at) != 5 { return 11 }

    var storage: [u8; 64]
    var buf: [u8;] = storage[0..64]
    const (n, from) = b.recv_from(&buf)
    if n != 5 { return 12 }
    if storage[0] != 0x68 || storage[4] != 0x6f { return 13 }
    if from.port() != a_at.port() { return 14 }
    if !from.is_loopback() { return 15 }

    // connected: send and read need no address
    a.connect(b_at)
    b.connect(a_at)

    if a.send(b"x") != 1 { return 16 }

    var one_store: [u8; 64]
    var one: [u8;] = one_store[0..64]
    if b.read(&one) != 1 { return 17 }
    if one_store[0] != 0x78 { return 18 }

    a.close()
    b.close()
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
