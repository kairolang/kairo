// An expired read timeout is TimedOut on every target: a blocking TCP
// receive from a silent peer with a 50 ms limit, and a UDP receive from
// nobody, both raise TimedOut after about that long. A non-blocking socket
// with nothing to read keeps the would-block meaning (IoError).

import sys::error::*
import sys::handle
import sys::handle::RawHandle
import sys::net
import sys::net::OsAddr
import sys::net::SocketAddr
import sys::time

// 1: TimedOut within 40 ms to 5 s; 2: TimedOut too soon or too late; 3: something else
fn timed_out(s: RawHandle, udp: bool) -> i32 {
    var storage: [u8; 8]
    var buf: [u8;] = storage[0..8]
    var from: OsAddr
    const t0 = time::monotonic_ns()
    try {
        if udp {
            net::recv_from(s, &buf, &from)
        } else {
            net::recv(s, &buf)
        }
    } catch e: TimedOut {
        const took = time::monotonic_ns() - t0
        return if took >= 40000000 && took < 5000000000 => 1 else => 2
    } catch {
        return 3
    }

    return 3
}

fn run() panic(NetError!) -> i32 {
    const any? = SocketAddr::parse("127.0.0.1:0")
    if any == null { return 10 }
    var listener = net::open(net::Family::V4, net::Kind::Stream)
    net::bind(listener.raw(), OsAddr::of(any))
    net::listen(listener.raw(), 1)
    var here: OsAddr
    net::local_addr(listener.raw(), &here)
    var client = net::open(net::Family::V4, net::Kind::Stream)
    net::connect(client.raw(), here)
    var peer: OsAddr
    var server = net::accept(listener.raw(), &peer)

    net::set_read_timeout(client.raw(), 50000000)
    const tcp = timed_out(client.raw(), false)
    if tcp != 1 { return 10 + tcp }

    var u = net::open(net::Family::V4, net::Kind::Datagram)
    net::bind(u.raw(), OsAddr::of(any))
    net::set_read_timeout(u.raw(), 50000000)
    const udp = timed_out(u.raw(), true)
    if udp != 1 { return 20 + udp }

    // non-blocking: nothing now is not a timeout
    net::set_nonblocking(client.raw(), true)
    var storage: [u8; 8]
    var buf: [u8;] = storage[0..8]
    try {
        net::recv(client.raw(), &buf)
        return 30
    } catch e: TimedOut {
        return 31
    } catch e: IoError {
    } catch {
        return 32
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
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: ok
