// The firmware's own rules for the network protocols, kept by the stack in
// inputs/fakenet.k: an operation ends later than its call and the firmware
// owns its token and buffers until then, an instance is reset before it is
// configured again, a datagram's buffer goes back to the driver, a child
// destroyed with tokens in flight aborts them. Each case below breaks one of
// the rules if sys::net does not keep it.

import os::uefi::misc::EfiResetShutdown
import os::uefi::uefibasetype::{EFI_HANDLE, EFI_STATUS, EFI_SUCCESS}
import os::uefi::uefispec::EFI_SYSTEM_TABLE
import self::inputs::fakenet
import sys::error::*
import sys::handle
import sys::net
import sys::net::OsAddr
import sys::net::SocketAddr
import sys::os_str::*
import sys::standin::netefi

fn say(const s: string) {
    var line = s.copy()
    line.push_string("\n")
    try {
        handle::write(handle::stdout(), OsStr::of(line).bytes())
    } catch {
    }
}

fn addr(const text: string) -> OsAddr {
    const a? = SocketAddr::parse(text)
    return OsAddr::of(a ?? SocketAddr::V4 { ip: net::Ipv4 { bits: 0 }, port: 0 })
}

fn text(const b: [const u8;]) -> string {
    return string::from_utf8(b) ?? "?"
}

fn port_of(raw: handle::RawHandle) panic(NetError!) -> u16 {
    var here: OsAddr
    net::local_addr(raw, &here)
    const a? = net::ip(here)
    if a == null { return 0 }
    return a.port()
}

fn listener(port: u16) panic(NetError!) -> net::Socket {
    var l = net::open(net::Family::V4, net::Kind::Stream)
    net::bind(l.raw(), OsAddr::of(SocketAddr::V4 { ip: net::Ipv4 { bits: 0 }, port: port }))
    net::listen(l.raw(), 2)
    return l
}

fn dial(port: u16) panic(NetError!) -> net::Socket {
    var c = net::open(net::Family::V4, net::Kind::Stream)
    net::connect(c.raw(), addr(f"10.0.2.15:{port}"))
    return c
}

fn take(const l: net::Socket) panic(NetError!) -> net::Socket {
    var peer: OsAddr
    return net::accept(l.raw(), &peer)
}

// Operations that end 3 ms after their call: a 20000-byte transfer, and a reply.
fn late() panic(NetError!) {
    fakenet::set_delay(3)
    var l = listener(7300)
    var c = dial(7300)
    var s = take(l)
    var big = [u8]::with_size(20000)
    for var i: usize = 0; i < big.size(); ++i {
        big[i] = (i % 241) as u8
    }

    var sent: usize = 0
    var got: usize = 0
    var bad: usize = 0
    var chunk = [u8]::with_size(4096)
    var view: [u8;] = chunk
    while got < big.size() {
        if sent < big.size() {
            const rest: [const u8;] = big[sent..big.size()]
            sent += net::send(c.raw(), rest)
        }

        const k = net::recv(s.raw(), &view)
        for var i: usize = 0; i < k; ++i {
            if chunk[i] != ((got + i) % 241) as u8 {
                ++bad
            }
        }

        got += k
    }

    say(f"late: {got} read, {bad} wrong")
    net::send(s.raw(), b"back")
    var small: [u8; 8]
    var sv: [u8;] = small[0..8]
    const n = net::recv(c.raw(), &sv)
    say(f"late reply: {text(sv[0..n])}")
    fakenet::set_delay(0)
}

// A datagram socket nobody bound gets a port of the stack's choosing, and a
// datagram goes only to the socket whose port it names.
fn ports() panic(NetError!) {
    var a = net::open(net::Family::V4, net::Kind::Datagram)
    net::bind(a.raw(), addr("0.0.0.0:9100"))
    var b = net::open(net::Family::V4, net::Kind::Datagram)
    var e = net::open(net::Family::V4, net::Kind::Datagram)
    net::send_to(b.raw(), b"to a", addr("10.0.2.15:9100"))
    say(f"unbound socket has its own port: {port_of(b.raw()) >= 49152}")
    net::bind(e.raw(), addr("0.0.0.0:0"))
    say(f"bound to port 0 gets one: {port_of(e.raw()) >= 49152 && port_of(e.raw()) != port_of(b.raw())}")
    var storage: [u8; 16]
    var buf: [u8;] = storage[0..16]
    var from: OsAddr
    const n = net::recv_from(a.raw(), &buf, &from)
    say(f"a got: {text(buf[0..n])}")
    net::set_nonblocking(e.raw(), true)
    try {
        net::recv_from(e.raw(), &buf, &from)
        say("e got a datagram for another port")
    } catch err: IoError {
        say("e got nothing")
    }
}

// A datagram that came while nobody was reading goes back to the driver when
// the socket closes.
fn recycle() panic(NetError!) {
    var u = net::open(net::Family::V4, net::Kind::Datagram)
    net::bind(u.raw(), addr("0.0.0.0:9200"))
    net::set_nonblocking(u.raw(), true)
    var storage: [u8; 16]
    var buf: [u8;] = storage[0..16]
    var from: OsAddr
    try {
        net::recv_from(u.raw(), &buf, &from)
    } catch err: IoError {
    }

    var w = net::open(net::Family::V4, net::Kind::Datagram)
    net::send_to(w.raw(), b"unread", addr("10.0.2.15:9200"))
    net::close(u)
    net::close(w)
    say(f"datagrams not given back: {fakenet::lost_recycles()}")
}

// An accept that finished and nobody took made a child; closing the listener
// destroys it.
fn untaken() panic(NetError!) {
    const before = fakenet::children_alive()
    var l = net::open(net::Family::V4, net::Kind::Stream)
    net::bind(l.raw(), addr("0.0.0.0:7400"))
    net::listen(l.raw(), 2)
    net::set_nonblocking(l.raw(), true)
    var peer: OsAddr
    try {
        net::accept(l.raw(), &peer)
    } catch err: IoError {
    }

    var c = net::open(net::Family::V4, net::Kind::Stream)
    net::connect(c.raw(), addr("10.0.2.15:7400"))
    net::close(l)
    net::close(c)
    say(f"children left: {fakenet::children_alive() - before}")
}

// A Close that never ends: shutdown gives up after its bound, and the token
// is the firmware's until the instance is reset.
fn stalled() panic(NetError!) {
    var l = listener(7500)
    var c = dial(7500)
    var s = take(l)
    fakenet::set_stall_close(true)
    net::shutdown(c.raw(), net::Shutdown::Write)
    say(f"shutdown returned, tokens in flight: {fakenet::in_flight() > 0}")
    try {
        net::send(c.raw(), b"x")
        say("send after shutdown: no error")
    } catch err: IoError {
        say("send after shutdown: refused")
    }

    net::close(c)
    net::close(s)
    fakenet::set_stall_close(false)
    say(f"after close: in flight {fakenet::in_flight()}, destroyed pending {fakenet::destroyed_pending()}")
}

// Which interface and which setup: the one with an address needs no policy
// change, one set up by hand is left alone, one with none asks for DHCP.
fn interfaces() panic(NetError!) {
    var a = net::open(net::Family::V4, net::Kind::Datagram)
    net::bind(a.raw(), addr("0.0.0.0:9300"))
    say(f"interface with an address: policy sets {fakenet::policy_sets()}")
    var x = net::open(net::Family::V4, net::Kind::Datagram)
    try {
        net::bind(x.raw(), addr("192.168.9.9:9301"))
        say("bind to an address no interface has: no error")
    } catch err: IoError {
        say(f"bind to an address no interface has: AddrNotAvailable {err.kind == ErrorKind::AddrNotAvailable}")
    }

    fakenet::set_interface(2)
    var m = net::open(net::Family::V4, net::Kind::Datagram)
    try {
        net::bind(m.raw(), addr("0.0.0.0:9302"))
        say("hand-made interface with no address: no error")
    } catch err: IoError {
        say(f"hand-made interface with no address: NetworkUnreachable {err.kind == ErrorKind::NetworkUnreachable}, policy sets {fakenet::policy_sets()}")
    }

    fakenet::set_interface(1)
    var d = net::open(net::Family::V4, net::Kind::Datagram)
    net::bind(d.raw(), addr("0.0.0.0:9303"))
    say(f"interface with none: DHCP asked {fakenet::policy_sets()} time, bound {port_of(d.raw())}")
    fakenet::set_interface(0)
}

// The firmware will not reset the instance: it may still hold the socket's
// tokens and buffers, so the socket is left allocated.
fn refused() panic(NetError!) {
    var l = listener(7600)
    var c = dial(7600)
    var s = take(l)
    fakenet::set_refuse_reset(true)
    try {
        net::close(c)
        say("close: no error")
    } catch err: IoError {
        say("close: raised")
    }

    fakenet::set_refuse_reset(false)
    say(f"sockets left allocated: {netefi::leaked()}")
    net::close(s)
}

fn check() panic(NetError!) {
    late()
    ports()
    recycle()
    untaken()
    stalled()
    interfaces()
    refused()
    say(f"contract breaks: {fakenet::violations()}")
}

ffi "c" fn efi_main(image: EFI_HANDLE, st: unsafe *EFI_SYSTEM_TABLE) -> EFI_STATUS {
    unsafe {
        if !fakenet::install_stack(st) {
            say("no stack installed")
        }
    }

    try {
        check()
        say("firmware done")
    } catch {
        say("failed")
    }

    unsafe {
        st->RuntimeServices->ResetSystem(EfiResetShutdown, EFI_SUCCESS, 0, &null)
    }
    return EFI_SUCCESS
}

// CHECK: late: 20000 read, 0 wrong
// CHECK-NEXT: late reply: back
// CHECK-NEXT: unbound socket has its own port: true
// CHECK-NEXT: bound to port 0 gets one: true
// CHECK-NEXT: a got: to a
// CHECK-NEXT: e got nothing
// CHECK-NEXT: datagrams not given back: 0
// CHECK-NEXT: children left: 0
// CHECK-NEXT: shutdown returned, tokens in flight: true
// CHECK-NEXT: send after shutdown: refused
// CHECK-NEXT: after close: in flight 0, destroyed pending 0
// CHECK-NEXT: interface with an address: policy sets 0
// CHECK-NEXT: bind to an address no interface has: AddrNotAvailable true
// CHECK-NEXT: hand-made interface with no address: NetworkUnreachable true, policy sets 0
// CHECK-NEXT: interface with none: DHCP asked 1 time, bound 9303
// CHECK-NEXT: close: raised
// CHECK-NEXT: sockets left allocated: 1
// CHECK-NEXT: contract breaks: 0
// CHECK-NEXT: firmware done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/gen.py sys gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi | %FileCheck %s %}
