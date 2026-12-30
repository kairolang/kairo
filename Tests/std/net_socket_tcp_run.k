// std::net::socket's TCP endpoints (Lib/std/net/socket.k): a TcpListener bound
// to 127.0.0.1 port 0, the port the OS chose read back through local_addr, a
// TcpStream connected to it, accept giving both the stream and the peer's
// address, a message echoed, write_all looping over short writes, each end
// seeing the other's address, the write side shut down so the other end reads
// 0, a write after that raising BrokenPipe rather than ending the program by
// signal, a consuming close reporting what the OS said, and a connect to the
// closed port refused.
//
// What this adds over Tests/sys/net_tcp_run.k is the std layer itself: that the
// owning types close on drop, that close reports, and that an address crosses
// the boundary as a SocketAddr with no OsAddr in sight.

import sys::error::*
import sys::handle
import std::net::socket
import std::net::addr::SocketAddr
import std::net::socket::Shutdown

fn run() panic(NetError!) -> i32 {
    var l = socket::TcpListener::bind(SocketAddr::any_v4(0), 4)
    const here = l.local_addr()
    if here.port() == 0 { return 10 }
    if !here.is_unspecified() { return 11 }

    // the client dials the port on the loopback, not 0.0.0.0
    const dial = SocketAddr::loopback_v4(here.port())
    var client = socket::TcpStream::connect(dial)
    client.set_nodelay(true)
    if !client.nodelay() { return 12 }

    const (server, peer) = l.accept()
    var srv = move server
    if peer.to_string() != client.local_addr().to_string() { return 13 }
    if srv.peer_addr().to_string() != client.local_addr().to_string() { return 14 }
    if !client.peer_addr().is_loopback() { return 15 }

    client.write_all(b"ping")
    var storage: [u8; 16]
    var buf: [u8;] = storage[0..16]
    const got = srv.read(&buf)
    if got != 4 || storage[0] != 0x70 { return 16 }

    srv.write_all(storage[0..got])
    var back_store: [u8; 16]
    var back: [u8;] = back_store[0..16]
    if client.read(&back) != 4 || back_store[3] != 0x67 { return 17 }

    // the peer reads 0 after the write side goes, and a write then fails
    client.shutdown(Shutdown::Write)
    if srv.read(&buf) != 0 { return 18 }
    try {
        client.write_all(b"x")
        return 19
    } catch e: IoError {
        if e.kind != ErrorKind::BrokenPipe { return 20 }
    } catch {
        return 21
    }

    // close reports; a drop would swallow it
    srv.close()
    l.close()

    try {
        var late = socket::TcpStream::connect(dial)
        return 22
    } catch e: ConnectionRefused {
    } catch {
        return 23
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
