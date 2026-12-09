// Calls every function of sys::net that WASI preview 2 has, the socket
// operations of sys::poll and a file through sys::fs, so a type check of
// this file checks each body for wasm32-wasip2.

import sys::error::*
import sys::fs
import sys::handle
import sys::net
import sys::net::OsAddr
import sys::net::SocketAddr
import sys::os_str::*
import sys::poll

fn drive() panic(NetError!) -> usize {
    var n: usize = 0
    const parsed? = SocketAddr::parse("127.0.0.1:0")
    if parsed == null { return 0 }
    var s = net::open(net::Family::V4, net::Kind::Stream)
    net::set_reuse_address(s.raw(), true)
    net::set_nonblocking(s.raw(), false)
    net::set_read_timeout(s.raw(), 1000000)
    net::set_write_timeout(s.raw(), null)
    net::bind(s.raw(), OsAddr::of(parsed))
    net::listen(s.raw(), 8)
    var here: OsAddr
    net::local_addr(s.raw(), &here)
    var c = net::open(net::Family::V4, net::Kind::Stream)
    net::connect(c.raw(), here)
    var peer: OsAddr
    var a = net::accept(s.raw(), &peer)
    net::peer_addr(c.raw(), &peer)
    n += net::send(c.raw(), b"hi")
    var storage: [u8; 8]
    var buf: [u8;] = storage[0..8]
    n += net::recv(a.raw(), &buf)
    net::shutdown(a.raw(), net::Shutdown::Both)
    var u = net::open(net::Family::V6, net::Kind::Datagram)
    n += net::send_to(u.raw(), b"x", here)
    var from: OsAddr
    n += net::recv_from(u.raw(), &buf, &from)
    for addr in net::lookup("localhost", 80) { n += addr.port() as usize }
    n += here.to_string().size() + here.bytes().size() + here.space().size()
    if net::family(here) == net::Family::V4 && net::ip(here) != null { n += 1 }
    var p = poll::Poller::create()
    var src = poll::Source()
    var rec = poll::Op()
    var space = peer.space()
    unsafe p.attach(&src, s.raw(), 1)
    unsafe p.submit_accept(&src, &rec, &space)
    unsafe p.submit_connect(&src, &rec, here.bytes())
    unsafe p.submit_recv(&src, &rec, &buf)
    unsafe p.submit_send(&src, &rec, b"x")
    unsafe p.submit_read(&src, &rec, &buf, null)
    const taken? = rec.take_socket()
    if taken != null { n += 1 }
    const got? = poll::read_nonblocking(c.raw(), &buf)
    if got != null { n += got }
    net::close(c)
    return n
}

fn file() panic(FsError!) -> usize {
    var h = fs::open(OsStr::of("f.txt"), fs::OpenOptions { write: true, create: true })
    var n = handle::write(h.raw(), b"wasip2")
    n += handle::write_at(h.raw(), b"!", 6)
    var storage: [u8; 8]
    var buf: [u8;] = storage[0..8]
    n += handle::read_at(h.raw(), &buf, 0)
    var parts: [[u8;]; 1] = [buf]
    var views: [[const u8;]; 1] = [buf[0..4]]
    var into: [[u8;];] = parts[0..1]
    var from: [[const u8;];] = views[0..1]
    n += handle::read_v(h.raw(), into)
    n += handle::write_v(h.raw(), from)
    return n + fs::size(OsStr::of("f.txt")) as usize
}

fn main() -> i32 {
    try {
        return (drive() + file()) as i32
    } catch {
        return 1
    }
}
