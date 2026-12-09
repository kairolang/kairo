// Calls every function of sys::net that UEFI has, and the socket operations
// of sys::poll, so a type check of this file checks each one's body for the
// UEFI target named on the command line. The Unix names a program may not
// build there are in use_unix.k.

import sys::error::*
import sys::net
import sys::net::OsAddr
import sys::net::SocketAddr
import sys::poll

fn drive() panic(NetError!) -> usize {
    var n: usize = 0
    const parsed? = SocketAddr::parse("10.0.2.15:0")
    if parsed == null { return 0 }
    var s = net::open(net::Family::V4, net::Kind::Stream)
    net::set_reuse_address(s.raw(), true)
    net::set_nodelay(s.raw(), true)
    if net::nodelay(s.raw()) { n += 1 }
    net::set_nonblocking(s.raw(), false)
    net::set_read_timeout(s.raw(), 1000000)
    net::set_write_timeout(s.raw(), null)
    net::set_linger(s.raw(), 1)
    net::bind(s.raw(), OsAddr::of(parsed))
    net::listen(s.raw(), 8)
    var here: OsAddr
    net::local_addr(s.raw(), &here)
    var c = net::open(net::Family::V6, net::Kind::Stream)
    net::connect(c.raw(), here)
    var peer: OsAddr
    var a = net::accept(s.raw(), &peer)
    net::peer_addr(c.raw(), &peer)
    n += net::send(c.raw(), b"hi")
    var storage: [u8; 8]
    var buf: [u8;] = storage[0..8]
    n += net::recv(a.raw(), &buf)
    net::shutdown(a.raw(), net::Shutdown::Both)
    var u = net::open(net::Family::V4, net::Kind::Datagram)
    n += net::send_to(u.raw(), b"x", here)
    var from: OsAddr
    n += net::recv_from(u.raw(), &buf, &from)
    for addr in net::lookup("example.org", 80) { n += addr.port() as usize }
    n += here.to_string().size() + here.bytes().size() + here.space().size()
    here.set_size(16)
    if net::family(here) == net::Family::V4 && !here.is_abstract() { n += 1 }
    var p = poll::Poller::create()
    var src = poll::Source()
    var rec = poll::Op()
    var space = peer.space()
    unsafe p.attach(&src, s.raw(), 1)
    unsafe p.submit_accept(&src, &rec, &space)
    unsafe p.submit_connect(&src, &rec, here.bytes())
    unsafe p.submit_recv(&src, &rec, &buf)
    unsafe p.submit_send(&src, &rec, b"x")
    const taken? = rec.take_socket()
    if taken != null { n += 1 }
    net::close(c)
    return n
}

fn main() -> i32 {
    try {
        return drive() as i32
    } catch {
        return 1
    }
}
