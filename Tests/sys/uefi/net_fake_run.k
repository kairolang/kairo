// sys::net and sys::poll's sockets on UEFI, against a network stack of the
// protocols' shape that lives in the program (inputs/fakenet.k), for a
// firmware that has none. TCP: a listener, a connect, an accept, bytes both
// ways, the end of the stream, a refused connect, a send to a closed peer.
// UDP: a bound port, a datagram to it and its sender, a datagram cut to the
// buffer, a port taken twice. DNS: a name, a name nobody knows, an IP
// literal. sys::poll: two sockets read through one poller, an accept and a
// connect in flight together, the time running out with nothing ready.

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
import sys::poll
import sys::poll::Completion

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

fn tcp() panic(NetError!) {
    var listener = net::open(net::Family::V4, net::Kind::Stream)
    net::bind(listener.raw(), addr("0.0.0.0:7000"))
    net::listen(listener.raw(), 4)
    var here: OsAddr
    net::local_addr(listener.raw(), &here)
    say(f"listening on {here.to_string()}")

    var client = net::open(net::Family::V4, net::Kind::Stream)
    net::connect(client.raw(), addr("10.0.2.15:7000"))
    var peer: OsAddr
    var server = net::accept(listener.raw(), &peer)
    var mine: OsAddr
    net::local_addr(client.raw(), &mine)
    say(f"the accepted peer is the client: {peer.to_string() == mine.to_string()}")
    var far: OsAddr
    net::peer_addr(client.raw(), &far)
    say(f"client peer {far.to_string()}")

    say(f"client sent {net::send(client.raw(), b"hello")}")
    var storage: [u8; 16]
    var buf: [u8;] = storage[0..16]
    var n = net::recv(server.raw(), &buf)
    say(f"server got {n}: {text(buf[0..n])}")
    say(f"server sent {net::send(server.raw(), buf[0..n])}")
    n = net::recv(client.raw(), &buf)
    say(f"client got {n}: {text(buf[0..n])}")

    // a bigger write than the socket takes at once comes back in pieces
    var big = [u8]::with_size(20000)
    for var i: usize = 0; i < big.size(); ++i {
        big[i] = (i % 251) as u8
    }

    var sent: usize = 0
    var got: usize = 0
    var bad: usize = 0
    var chunk = [u8]::with_size(4096)
    var view: [u8;] = chunk
    while got < big.size() {
        if sent < big.size() {
            const rest: [const u8;] = big[sent..big.size()]
            sent += net::send(client.raw(), rest)
        }

        const k = net::recv(server.raw(), &view)
        for var i: usize = 0; i < k; ++i {
            if chunk[i] != ((got + i) % 251) as u8 {
                ++bad
            }
        }

        got += k
    }

    say(f"big {sent} sent, {got} read, {bad} wrong")

    var c = client
    net::close(c)
    n = net::recv(server.raw(), &buf)
    say(f"after close the server reads {n}")
    // the first send to a gone peer is queued, as a kernel's is; the
    // failure comes with the next
    var broken = false
    for var i: i32 = 0; i < 4 && !broken; ++i {
        try {
            net::send(server.raw(), b"x")
        } catch e: IoError {
            broken = e.kind == ErrorKind::BrokenPipe
        }
    }

    say(f"send to a closed peer: BrokenPipe {broken}")

    var lone = net::open(net::Family::V4, net::Kind::Stream)
    try {
        net::connect(lone.raw(), addr("10.0.2.15:7001"))
        say("connect to nothing: no error")
    } catch e: ConnectionRefused {
        say("connect to nothing: refused")
    }
}

fn udp() panic(NetError!) {
    var a = net::open(net::Family::V4, net::Kind::Datagram)
    net::bind(a.raw(), addr("0.0.0.0:9000"))
    var b = net::open(net::Family::V4, net::Kind::Datagram)
    say(f"send_to {net::send_to(b.raw(), b"ping", addr("10.0.2.15:9000"))}")
    var storage: [u8; 16]
    var buf: [u8;] = storage[0..16]
    var from: OsAddr
    var n = net::recv_from(a.raw(), &buf, &from)
    say(f"a got {n}: {text(buf[0..n])}")
    var mine: OsAddr
    net::local_addr(b.raw(), &mine)
    say(f"sender is b: {from.to_string() == mine.to_string()}")

    net::send_to(b.raw(), b"0123456789", addr("10.0.2.15:9000"))
    var small: [u8; 4]
    var cut: [u8;] = small[0..4]
    n = net::recv_from(a.raw(), &cut, &from)
    say(f"cut to {n}: {text(cut[0..n])}")

    var c = net::open(net::Family::V4, net::Kind::Datagram)
    try {
        net::bind(c.raw(), addr("0.0.0.0:9000"))
        say("bind twice: no error")
    } catch e: IoError {
        say(f"bind twice: AddrInUse {e.kind == ErrorKind::AddrInUse}")
    }
}

fn dns() panic(NetError!) {
    const found = net::lookup("fake.test", 80)
    say(f"fake.test is {found[0].to_string()}")
    try {
        net::lookup("nobody.test", 80)
        say("nobody.test: no error")
    } catch e: NotFound {
        say("nobody.test: NotFound")
    }

    say(f"literal {net::lookup("10.1.2.3", 8)[0].to_string()}")
}

// what a wait said, per key
struct Tally {
    var finished: usize = 0
    var bytes:    usize = 0
    var failed:   usize = 0
}

fn gather(@inout p: poll::Poller, @inout t: [Tally;], want: usize) panic(NetError!) -> bool {
    var got: [Completion] = []
    var seen: usize = 0
    for var round: i32 = 0; round < 100 && seen < want; ++round {
        p.wait(&got, 50000000)
        for const done in got {
            seen += 1
            match done {
                case .Finished(const key, const token, const bytes) {
                    t[key].finished += 1
                    t[key].bytes += bytes
                }
                case .Failed(const key, const token, const error) {
                    t[key].failed += 1
                }
                case .Cancelled(const key, const token) {
                    t[key].failed += 100
                }
                case .ChildExited(const key) {
                    t[key].failed += 100
                }
            }
        }
    }

    return seen == want
}

fn polling() panic(NetError!) {
    var p = poll::Poller::create()
    var listener = net::open(net::Family::V4, net::Kind::Stream)
    net::bind(listener.raw(), addr("0.0.0.0:7100"))
    net::listen(listener.raw(), 4)
    var c1 = net::open(net::Family::V4, net::Kind::Stream)
    var c2 = net::open(net::Family::V4, net::Kind::Stream)
    var store: [Tally; 8]
    var t: [Tally;] = store[0..8]
    var lsrc = poll::Source()
    var s1 = poll::Source()
    var s2 = poll::Source()
    var accepting = poll::Op()
    var connecting = poll::Op()
    var peer: OsAddr
    var space = peer.space()
    unsafe p.attach(&lsrc, listener.raw(), 1)
    unsafe p.attach(&s1, c1.raw(), 2)
    unsafe p.submit_accept(&lsrc, &accepting, &space)
    unsafe p.submit_connect(&s1, &connecting, addr("10.0.2.15:7100").bytes())
    say(f"accept and connect finished: {gather(&p, &t, 2)} {store[1].finished} {store[2].finished}")
    const taken? = accepting.take_socket()
    say(f"the accepted socket is there: {taken != null}")
    var a1 = unsafe net::Socket::adopt(taken ?? handle::RawHandle { value: -1 })

    // a second connection, and both accepted ends read through the poller
    var accepting2 = poll::Op()
    unsafe p.submit_accept(&lsrc, &accepting2, &space)
    var s3 = poll::Source()
    unsafe p.attach(&s3, c2.raw(), 3)
    var connecting2 = poll::Op()
    unsafe p.submit_connect(&s3, &connecting2, addr("10.0.2.15:7100").bytes())
    say(f"second pair finished: {gather(&p, &t, 2)}")
    var a2 = unsafe net::Socket::adopt(accepting2.take_socket() ?? handle::RawHandle { value: -1 })

    var asrc1 = poll::Source()
    var asrc2 = poll::Source()
    unsafe p.attach(&asrc1, a1.raw(), 4)
    unsafe p.attach(&asrc2, a2.raw(), 5)
    var store1: [u8; 8]
    var store2: [u8; 8]
    var b1: [u8;] = store1[0..8]
    var b2: [u8;] = store2[0..8]
    var r1 = poll::Op()
    var r2 = poll::Op()
    unsafe p.submit_recv(&asrc1, &r1, &b1)
    unsafe p.submit_recv(&asrc2, &r2, &b2)

    // nothing yet: the wait ends with the time
    var none: [Completion] = []
    p.wait(&none, 30000000)
    say(f"nothing ready: {none.size()}")

    // the second pair's client writes first: only that read finishes
    net::send(c2.raw(), b"two")
    say(f"one read: {gather(&p, &t, 1)} key5 {store[5].bytes} key4 {store[4].finished}")
    net::send(c1.raw(), b"one!")
    say(f"the other: {gather(&p, &t, 1)} key4 {store[4].bytes}")
    say(f"data: {text(b1[0..4])} {text(b2[0..3])}")

    // a send through the poller and a read of the end of the stream
    var w = poll::Op()
    unsafe p.submit_send(&s1, &w, b"via poll")
    say(f"submit_send: {gather(&p, &t, 1)} key2 {store[2].bytes}")
    var rc = poll::Op()
    var rb: [u8;] = store1[0..8]
    unsafe p.submit_recv(&s1, &rc, &rb)
    net::send(a1.raw(), b"back")
    say(f"client read: {gather(&p, &t, 1)} {store[2].bytes}")
    var cc = c1
    unsafe p.detach(&s1)
    net::close(cc)
    var r3 = poll::Op()
    unsafe p.submit_recv(&asrc1, &r3, &b1)
    say(f"end of stream: {gather(&p, &t, 1)} key4 {store[4].finished}")
    unsafe p.detach(&lsrc)
    unsafe p.detach(&s3)
    unsafe p.detach(&asrc1)
    unsafe p.detach(&asrc2)
}

fn check() panic(NetError!) {
    tcp()
    udp()
    dns()
    polling()
}

ffi "c" fn efi_main(image: EFI_HANDLE, st: unsafe *EFI_SYSTEM_TABLE) -> EFI_STATUS {
    unsafe {
        if !fakenet::install_stack(st) {
            say("no stack installed")
        }
    }

    try {
        check()
        say("net done")
    } catch {
        say("failed")
    }

    unsafe {
        st->RuntimeServices->ResetSystem(EfiResetShutdown, EFI_SUCCESS, 0, &null)
    }
    return EFI_SUCCESS
}

// CHECK: listening on 10.0.2.15:7000
// CHECK-NEXT: the accepted peer is the client: true
// CHECK-NEXT: client peer 10.0.2.15:7000
// CHECK-NEXT: client sent 5
// CHECK-NEXT: server got 5: hello
// CHECK-NEXT: server sent 5
// CHECK-NEXT: client got 5: hello
// CHECK-NEXT: big 20000 sent, 20000 read, 0 wrong
// CHECK-NEXT: after close the server reads 0
// CHECK-NEXT: send to a closed peer: BrokenPipe true
// CHECK-NEXT: connect to nothing: refused
// CHECK-NEXT: send_to 4
// CHECK-NEXT: a got 4: ping
// CHECK-NEXT: sender is b: true
// CHECK-NEXT: cut to 4: 0123
// CHECK-NEXT: bind twice: AddrInUse true
// CHECK-NEXT: fake.test is 10.0.2.99:80
// CHECK-NEXT: nobody.test: NotFound
// CHECK-NEXT: literal 10.1.2.3:8
// CHECK-NEXT: accept and connect finished: true 1 1
// CHECK-NEXT: the accepted socket is there: true
// CHECK-NEXT: second pair finished: true
// CHECK-NEXT: nothing ready: 0
// CHECK-NEXT: one read: true key5 3 key4 0
// CHECK-NEXT: the other: true key4 4
// CHECK-NEXT: data: one! two
// CHECK-NEXT: submit_send: true key2 8
// CHECK-NEXT: client read: true 12
// CHECK-NEXT: end of stream: true key4 2
// CHECK-NEXT: net done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi | %FileCheck %s %}
