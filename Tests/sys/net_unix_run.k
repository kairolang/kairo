// Unix sockets: a stream pair over a path (the listener's name is the path,
// the connecting end is unnamed), and a datagram socket bound to a Linux
// abstract name. The names that do not fit or hold a zero byte are refused.

import sys::args
import sys::error::*
import sys::handle
import sys::net
import sys::net::OsAddr

fn run() panic(NetError!) -> i32 {
    const arg? = args::get(1)
    if arg == null { return 10 }
    const path = arg.bytes()

    var listener = net::open(net::Family::Unix, net::Kind::Stream)
    net::bind(listener.raw(), OsAddr::unix(path))
    net::listen(listener.raw(), 2)
    var named: OsAddr
    net::local_addr(listener.raw(), &named)
    const name? = net::unix_name(named)
    if name == null || name.size() != path.size() || named.is_abstract() { return 11 }

    var client = net::open(net::Family::Unix, net::Kind::Stream)
    net::connect(client.raw(), OsAddr::unix(path))
    var peer: OsAddr
    var server = net::accept(listener.raw(), &peer)
    if peer.to_string() != "(unnamed)" { return 12 }
    var theirs: OsAddr
    net::peer_addr(client.raw(), &theirs)
    if theirs.to_string() != named.to_string() { return 13 }

    if net::send(client.raw(), b"over a path") != 11 { return 14 }
    var storage: [u8; 32]
    var buf: [u8;] = storage[0..32]
    if net::recv(server.raw(), &buf) != 11 || storage[10] != 0x68 { return 15 }

    // an abstract name lives in no file system; the OS gives back its length
    var dgram = net::open(net::Family::Unix, net::Kind::Datagram)
    net::bind(dgram.raw(), OsAddr::unix_abstract(path))
    var abs: OsAddr
    net::local_addr(dgram.raw(), &abs)
    const abs_name? = net::unix_name(abs)
    if !abs.is_abstract() || abs_name == null || abs_name.size() != path.size() { return 16 }
    if abs.to_string().size() != path.size() + 1 { return 17 }
    var sender = net::open(net::Family::Unix, net::Kind::Datagram)
    if net::send_to(sender.raw(), b"abstract", abs) != 8 { return 18 }
    var from: OsAddr
    if net::recv_from(dgram.raw(), &buf, &from) != 8 || storage[0] != 0x61 { return 19 }

    // a zero byte inside, nothing at all, and a path past sun_path are refused
    var refused: i32 = 0
    try { OsAddr::unix(b"a\x00b") } catch e: IoError { if e.kind == ErrorKind::InvalidInput { refused += 1 } }
    try { OsAddr::unix(b"") } catch e: IoError { if e.kind == ErrorKind::InvalidInput { refused += 1 } }
    var long_store: [u8; 120]
    for var i: usize = 0; i < 120; ++i { long_store[i] = 0x61 }
    try { OsAddr::unix(long_store[0..120]) } catch e: IoError { if e.kind == ErrorKind::InvalidInput { refused += 1 } }
    if refused != 3 { return 20 }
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
// RUN: rm -rf %t.sys %t.exe %t.sock
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: %t.exe %t.sock | %FileCheck %s
// RUN: rm -f %t.sock
// CHECK: ok
