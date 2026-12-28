// The error each socket failure raises on WASI preview 2, the same as on
// the hosted targets: a connect to a closed port is ConnectionRefused, a
// bind to an address in use AddrInUse, and a send that waits past the
// write limit TimedOut; a UDP socket takes both limits.

import sys::error::*
import sys::handle
import sys::handle::RawHandle
import sys::net
import sys::net::OsAddr
import sys::net::SocketAddr

fn refused(at: OsAddr) panic(NetError!) -> i32 {
    var c = net::open(net::Family::V4, net::Kind::Stream)
    try {
        net::connect(c.raw(), at)
        return 1
    } catch e: ConnectionRefused {
        return 0
    } catch {
        return 2
    }
}

fn in_use(at: OsAddr) panic(NetError!) -> i32 {
    var s = net::open(net::Family::V4, net::Kind::Stream)
    try {
        net::bind(s.raw(), at)
        return 1
    } catch e: IoError {
        return if e.kind == ErrorKind::AddrInUse => 0 else => 2
    } catch {
        return 3
    }
}

// fills the peer's window until a send waits past its 50 ms limit
fn send_times_out(c: RawHandle) panic(NetError!) -> i32 {
    var block = [u8]::with_size(65536)
    var view: [const u8;] = block
    net::set_write_timeout(c, 50000000)
    try {
        for var i: i32 = 0; i < 16384; ++i {
            net::send(c, view)
        }
    } catch e: TimedOut {
        return 0
    } catch {
        return 1
    }

    return 2
}

fn run() panic(NetError!) -> i32 {
    const any? = SocketAddr::parse("127.0.0.1:0")
    if any == null { return 10 }
    var listener = net::open(net::Family::V4, net::Kind::Stream)
    net::bind(listener.raw(), OsAddr::of(any))
    net::listen(listener.raw(), 4)
    var here: OsAddr
    net::local_addr(listener.raw(), &here)

    const b = in_use(here)
    if b != 0 { return 20 + b }

    var client = net::open(net::Family::V4, net::Kind::Stream)
    net::connect(client.raw(), here)
    var peer: OsAddr
    var server = net::accept(listener.raw(), &peer)
    const w = send_times_out(client.raw())
    if w != 0 { return 30 + w }

    // a closed port: the listener's, once it is gone
    net::close(listener)
    const r = refused(here)
    if r != 0 { return 40 + r }

    // UDP keeps both limits; a datagram to an open socket still goes
    var u = net::open(net::Family::V4, net::Kind::Datagram)
    net::bind(u.raw(), OsAddr::of(any))
    net::set_write_timeout(u.raw(), 50000000)
    net::set_read_timeout(u.raw(), 50000000)
    var at_u: OsAddr
    net::local_addr(u.raw(), &at_u)
    if net::send_to(u.raw(), b"x", at_u) != 1 { return 50 }
    handle::write(handle::stdout(), b"errors ok\n")
    return 0
}

fn main() -> i32 {
    try {
        return run()
    } catch {
        return 99
    }
}
