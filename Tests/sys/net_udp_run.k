// A UDP round trip over the loopback: two sockets bound to 127.0.0.1 port 0,
// a datagram one way and the reply sent to the address it came from, and a
// datagram longer than the buffer cut to the buffer.

import sys::error::*
import sys::handle
import sys::net
import sys::net::OsAddr
import sys::net::SocketAddr

fn bound_socket() panic(NetError!) -> net::Socket {
    const any? = SocketAddr::parse("127.0.0.1:0")
    var s = net::open(net::Family::V4, net::Kind::Datagram)
    if any != null {
        net::bind(s.raw(), OsAddr::of(any))
    }

    return s
}

fn run() panic(NetError!) -> i32 {
    var a = bound_socket()
    var b = bound_socket()
    var at_a: OsAddr
    var at_b: OsAddr
    net::local_addr(a.raw(), &at_a)
    net::local_addr(b.raw(), &at_b)
    if net::family(at_b) != net::Family::V4 { return 10 }

    if net::send_to(a.raw(), b"hello", at_b) != 5 { return 11 }
    var storage: [u8; 16]
    var buf: [u8;] = storage[0..16]
    var from: OsAddr
    if net::recv_from(b.raw(), &buf, &from) != 5 || storage[4] != 0x6F { return 12 }
    if from.to_string() != at_a.to_string() { return 13 }

    if net::send_to(b.raw(), b"ok", from) != 2 { return 14 }
    var back: OsAddr
    if net::recv_from(a.raw(), &buf, &back) != 2 || storage[1] != 0x6B { return 15 }
    if back.to_string() != at_b.to_string() { return 16 }

    // the rest of a datagram that does not fit is dropped
    if net::send_to(a.raw(), b"abcdef", at_b) != 6 { return 17 }
    var small_store: [u8; 3]
    var small: [u8;] = small_store[0..3]
    if net::recv_from(b.raw(), &small, &from) != 3 || small_store[2] != 0x63 { return 18 }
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
