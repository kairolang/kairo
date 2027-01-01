// std::net::socket's UdpSocket (Lib/std/net/socket.k): two sockets bound to
// 127.0.0.1 port 0, a message sent with send_to and received with recv_from
// giving the sender's address, a reply back to that address, connect fixing a
// default peer so send and read work without one, a message longer than the
// buffer truncated rather than raising, a read timeout raising TimedOut, and a
// consuming close reporting what the OS said.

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

    if a.send_to(b"ping", b_at) != 4 { return 11 }
    var storage: [u8; 16]
    var buf: [u8;] = storage[0..16]
    const (n, from) = b.recv_from(&buf)
    if n != 4 || storage[0] != 0x70 { return 12 }
    if from.port() != a_at.port() { return 13 }
    if !from.is_loopback() { return 14 }

    if b.send_to(b"pong", from) != 4 { return 15 }
    var back_store: [u8; 16]
    var back: [u8;] = back_store[0..16]
    const (m, who) = a.recv_from(&back)
    if m != 4 || back_store[0] != 0x70 { return 16 }
    if who.port() != b_at.port() { return 17 }

    // connect fixes the peer: send and read need no address
    a.connect(b_at)
    if a.send(b"c") != 1 { return 18 }
    var one_store: [u8; 4]
    var one: [u8;] = one_store[0..4]
    if b.read(&one) != 1 || one_store[0] != 0x63 { return 19 }

    // a message longer than the buffer is truncated, not an error
    if b.send_to(b"0123456789", a_at) != 10 { return 20 }
    var small_store: [u8; 4]
    var small: [u8;] = small_store[0..4]
    if a.read(&small) != 4 { return 21 }

    // nothing is coming: the read gives up instead of waiting
    a.set_read_timeout(50000000)
    try {
        a.read(&small)
        return 22
    } catch e: TimedOut {
    } catch {
        return 23
    }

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
