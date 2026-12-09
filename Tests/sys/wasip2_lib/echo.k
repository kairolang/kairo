// sockets on WASI preview 2, in one program: a TCP echo through a
// listener it owns, a UDP datagram between two of its sockets, the
// address of localhost, and a receive that sys::poll finishes when the
// bytes arrive.

import sys::error::*
import sys::handle
import sys::net
import sys::net::OsAddr
import sys::net::SocketAddr
import sys::poll
import sys::poll::Completion

fn say(line: [const u8;]) panic(NetError!) {
    handle::write(handle::stdout(), line)
}

fn same(a: [const u8;], b: [const u8;]) -> bool {
    if a.size() != b.size() { return false }
    for var i: usize = 0; i < a.size(); ++i {
        if a[i] != b[i] { return false }
    }

    return true
}

fn tcp() panic(NetError!) -> i32 {
    const any? = SocketAddr::parse("127.0.0.1:0")
    if any == null { return 10 }
    var listener = net::open(net::Family::V4, net::Kind::Stream)
    net::bind(listener.raw(), OsAddr::of(any))
    net::listen(listener.raw(), 4)
    var here: OsAddr
    net::local_addr(listener.raw(), &here)
    var client = net::open(net::Family::V4, net::Kind::Stream)
    net::connect(client.raw(), here)
    var peer: OsAddr
    var server = net::accept(listener.raw(), &peer)
    if net::family(peer) != net::Family::V4 { return 11 }

    var storage: [u8; 16]
    var buf: [u8;] = storage[0..16]
    if net::send(client.raw(), b"ping") != 4 { return 12 }
    const n = net::recv(server.raw(), &buf)
    if net::send(server.raw(), buf[0..n]) != n { return 13 }
    var back: [u8; 16]
    var view: [u8;] = back[0..16]
    const m = net::recv(client.raw(), &view)
    if !same(back[0..m], b"ping") { return 14 }
    net::shutdown(client.raw(), net::Shutdown::Write)
    if net::recv(server.raw(), &buf) != 0 { return 15 }
    say(b"tcp echo: ping\n")
    return 0
}

fn udp() panic(NetError!) -> i32 {
    const any? = SocketAddr::parse("127.0.0.1:0")
    if any == null { return 20 }
    var a = net::open(net::Family::V4, net::Kind::Datagram)
    var b = net::open(net::Family::V4, net::Kind::Datagram)
    net::bind(a.raw(), OsAddr::of(any))
    net::bind(b.raw(), OsAddr::of(any))
    var at_b: OsAddr
    net::local_addr(b.raw(), &at_b)
    if net::send_to(a.raw(), b"datagram", at_b) != 8 { return 21 }
    var storage: [u8; 16]
    var buf: [u8;] = storage[0..16]
    var from: OsAddr
    const n = net::recv_from(b.raw(), &buf, &from)
    if !same(storage[0..n], b"datagram") { return 22 }
    var at_a: OsAddr
    net::local_addr(a.raw(), &at_a)
    const fa? = net::ip(from)
    const aa? = net::ip(at_a)
    if fa == null || aa == null || fa.port() != aa.port() { return 23 }
    say(b"udp: datagram from the sender's port\n")
    return 0
}

fn lookup() panic(NetError!) -> i32 {
    var loopback = false
    for addr in net::lookup("localhost", 7) {
        if addr.port() != 7 { return 30 }
        const text = addr.to_string()
        if text == "127.0.0.1:7" || text == "[::1]:7" { loopback = true }
    }

    if !loopback { return 31 }
    say(b"lookup localhost: loopback\n")
    return 0
}

fn polled() panic(NetError!) -> i32 {
    const any? = SocketAddr::parse("127.0.0.1:0")
    if any == null { return 40 }
    var listener = net::open(net::Family::V4, net::Kind::Stream)
    net::bind(listener.raw(), OsAddr::of(any))
    net::listen(listener.raw(), 4)
    var here: OsAddr
    net::local_addr(listener.raw(), &here)
    var client = net::open(net::Family::V4, net::Kind::Stream)
    net::connect(client.raw(), here)
    var peer: OsAddr
    var server = net::accept(listener.raw(), &peer)

    var p = poll::Poller::create()
    var src = poll::Source()
    var rec = poll::Op()
    var storage: [u8; 16]
    var buf: [u8;] = storage[0..16]
    // a socket with nothing in it: a read that may not wait does not
    const early? = poll::read_nonblocking(server.raw(), &buf)
    if early != null { return 46 }
    unsafe p.attach(&src, server.raw(), 5)
    // a plain read, not a receive: it waits for the bytes all the same
    unsafe p.submit_read(&src, &rec, &buf, null)
    var got: [Completion] = []
    // nothing sent yet: a short wait ends with nothing
    p.wait(&got, 20000000)
    if got.size() != 0 { return 41 }
    net::send(client.raw(), b"ready")
    var got_bytes: usize = 0
    for var round: i32 = 0; round < 100 && got_bytes == 0; ++round {
        p.wait(&got, 50000000)
        for const done in got {
            match done {
                case .Finished(const key, const token, const bytes) {
                    if key == 5 { got_bytes = bytes }
                }
                case .Failed(const key, const token, const error) { return 42 }
                case .Cancelled(const key, const token) { return 43 }
                case .ChildExited(const key) { return 44 }
            }
        }
    }

    if got_bytes != 5 || !same(storage[0..5], b"ready") { return 45 }
    unsafe p.detach(&src)
    say(b"poll recv: ready\n")
    return 0
}

fn main() -> i32 {
    try {
        var r = tcp()
        if r == 0 { r = udp() }
        if r == 0 { r = lookup() }
        if r == 0 { r = polled() }
        return r
    } catch {
        return 100
    }
}
