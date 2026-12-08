// A TCP echo over the loopback with sys::net's blocking calls: a listener on
// 127.0.0.1 port 0, a client that connects to the port it got, a message
// sent and echoed back, the write side shut down so the other end reads 0,
// a send after that failing as BrokenPipe and not by SIGPIPE, a connect to a
// closed port refused, and the options a std::net sets.

import sys::error::*
import sys::handle
import sys::net
import sys::net::OsAddr
import sys::net::SocketAddr

fn run() panic(NetError!) -> i32 {
    const any? = SocketAddr::parse("127.0.0.1:0")
    if any == null { return 10 }
    var listener = net::open(net::Family::V4, net::Kind::Stream)
    net::set_reuse_address(listener.raw(), true)
    net::bind(listener.raw(), OsAddr::of(any))
    net::listen(listener.raw(), 4)
    var here: OsAddr
    net::local_addr(listener.raw(), &here)
    const bound? = net::ip(here)
    if bound == null || bound.port() == 0 { return 11 }

    var client = net::open(net::Family::V4, net::Kind::Stream)
    net::set_nodelay(client.raw(), true)
    if !net::nodelay(client.raw()) { return 12 }
    net::set_nodelay(client.raw(), false)
    if net::nodelay(client.raw()) { return 13 }
    net::set_read_timeout(client.raw(), 5000000000)
    net::set_write_timeout(client.raw(), 5000000000)
    net::set_read_timeout(client.raw(), null)
    net::set_linger(client.raw(), 1)
    net::set_linger(client.raw(), null)
    net::set_nonblocking(client.raw(), true)
    net::set_nonblocking(client.raw(), false)
    net::connect(client.raw(), here)

    // each end sees the other's address
    var peer: OsAddr
    var server = net::accept(listener.raw(), &peer)
    var mine: OsAddr
    net::local_addr(client.raw(), &mine)
    if peer.to_string() != mine.to_string() { return 14 }
    var theirs: OsAddr
    net::peer_addr(client.raw(), &theirs)
    if theirs.to_string() != here.to_string() { return 15 }

    if net::send(client.raw(), b"ping") != 4 { return 16 }
    var storage: [u8; 16]
    var buf: [u8;] = storage[0..16]
    const got = net::recv(server.raw(), &buf)
    if got != 4 || storage[0] != 0x70 { return 17 }
    if net::send(server.raw(), storage[0..got]) != 4 { return 18 }
    var back_store: [u8; 16]
    var back: [u8;] = back_store[0..16]
    if net::recv(client.raw(), &back) != 4 || back_store[3] != 0x67 { return 19 }

    // shut down: the other end reads 0, and a send on the closed side
    // fails as BrokenPipe instead of a signal ending the program
    net::shutdown(client.raw(), net::Shutdown::Write)
    if net::recv(server.raw(), &buf) != 0 { return 20 }
    try {
        net::send(client.raw(), b"x")
        return 21
    } catch e: IoError {
        if e.kind != ErrorKind::BrokenPipe { return 22 }
    } catch {
        return 23
    }

    net::close(server)
    net::close(listener)

    // nothing listens on the port now
    var late = net::open(net::Family::V4, net::Kind::Stream)
    try {
        net::connect(late.raw(), here)
        return 24
    } catch e: ConnectionRefused {
    } catch {
        return 25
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
