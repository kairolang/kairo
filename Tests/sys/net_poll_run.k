// sys::poll's socket operations on the host, once on the backend the kernel
// gives (io_uring where the process may use it) and once with io_uring
// refused, which is epoll: an accept and a connect in flight together, the
// accepted socket taken from its Op with the peer's address, a receive and a
// send, the end of the stream as a receive of 0, and a connect to a closed
// port failing as a completion; then the same accept, connect and receive
// on a Unix socket at the path given (AcceptEx and ConnectEx on Windows).

import sys::args
import sys::error::*
import sys::handle
import sys::handle::RawHandle
import sys::net
import sys::net::OsAddr
import sys::net::SocketAddr
import sys::poll
import sys::poll::Completion

// what a run of completions said, per key
struct Tally {
    var finished: usize = 0
    var bytes:    usize = 0
    var failed:   usize = 0
    var refused:  usize = 0
}

// Waits until `want` completions have come; false when they do not within
// ten seconds. Key k's results go to tallies[k].
fn gather(@inout p: poll::Poller, @inout t: [Tally;], want: usize) panic(NetError!) -> bool {
    var got: [Completion] = []
    var seen: usize = 0
    for var round: i32 = 0; round < 200 && seen < want; ++round {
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
                    try {
                        raise_io(error)
                    } catch e: ConnectionRefused {
                        t[key].refused += 1
                    } catch {
                    }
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

fn run() panic(NetError!) -> i32 {
    eval if defined!(POLL_EPOLL) {
        poll::test_allow_io_uring(false)
    }

    var p = poll::Poller::create()
    eval if defined!(__linux__) {
        if p.test_on_io_uring() {
            handle::write(handle::stdout(), b"backend: io_uring\n")
        } else {
            handle::write(handle::stdout(), b"backend: epoll\n")
        }
    } else {
        handle::write(handle::stdout(), b"backend: os\n")
    }

    const any? = SocketAddr::parse("127.0.0.1:0")
    if any == null { return 10 }
    var listener = net::open(net::Family::V4, net::Kind::Stream)
    net::bind(listener.raw(), OsAddr::of(any))
    net::listen(listener.raw(), 4)
    var here: OsAddr
    net::local_addr(listener.raw(), &here)
    var client = net::open(net::Family::V4, net::Kind::Stream)

    var store: [Tally; 6]
    var t: [Tally;] = store[0..6]
    var lsrc = poll::Source()
    var csrc = poll::Source()
    var accepting = poll::Op()
    var connecting = poll::Op()
    var peer: OsAddr
    var peer_space = peer.space()
    unsafe p.attach(&lsrc, listener.raw(), 1)
    unsafe p.attach(&csrc, client.raw(), 2)
    unsafe p.submit_accept(&lsrc, &accepting, &peer_space)
    unsafe p.submit_connect(&csrc, &connecting, here.bytes())
    if !gather(&p, &t, 2) { return 11 }
    if store[1].finished != 1 || store[2].finished != 1 || store[1].bytes == 0 { return 12 }

    // the accepted socket comes out of its Op once, with the peer's address
    const taken? = accepting.take_socket()
    if taken == null || accepting.take_socket() != null { return 13 }
    var server = unsafe net::Socket::adopt(taken)
    peer.set_size(store[1].bytes)
    var mine: OsAddr
    net::local_addr(client.raw(), &mine)
    if peer.to_string() != mine.to_string() { return 14 }

    var ssrc = poll::Source()
    var receiving = poll::Op()
    var sending = poll::Op()
    var storage: [u8; 16]
    var buf: [u8;] = storage[0..16]
    unsafe p.attach(&ssrc, server.raw(), 3)
    unsafe p.submit_recv(&ssrc, &receiving, &buf)
    unsafe p.submit_send(&csrc, &sending, b"polled")
    if !gather(&p, &t, 2) { return 15 }
    if store[3].bytes != 6 || store[2].bytes != 6 || storage[5] != 0x64 { return 16 }

    // the client's write side shut: the next receive finishes with nothing
    net::shutdown(client.raw(), net::Shutdown::Write)
    unsafe p.submit_recv(&ssrc, &receiving, &buf)
    if !gather(&p, &t, 1) { return 17 }
    if store[3].finished != 2 || store[3].bytes != 6 { return 18 }

    unsafe p.detach(&ssrc)
    unsafe p.detach(&csrc)
    unsafe p.detach(&lsrc)
    net::close(listener)

    // nothing listens now: the connect fails as a completion
    var late = net::open(net::Family::V4, net::Kind::Stream)
    var lsrc2 = poll::Source()
    var refused = poll::Op()
    unsafe p.attach(&lsrc2, late.raw(), 4)
    unsafe p.submit_connect(&lsrc2, &refused, here.bytes())
    if !gather(&p, &t, 1) { return 19 }
    if store[4].failed != 1 || store[4].refused != 1 { return 20 }
    unsafe p.detach(&lsrc2)
    return unix(&p, &t)
}

// The accept, connect and receive on a stream Unix socket.
fn unix(@inout p: poll::Poller, @inout t: [Tally;]) panic(NetError!) -> i32 {
    // no path given: the Unix part is skipped (Wine's ws2_32 has no AF_UNIX)
    const arg? = args::get(1)
    if arg == null { return 0 }
    const at = OsAddr::unix(arg.bytes())
    var listener = net::open(net::Family::Unix, net::Kind::Stream)
    net::bind(listener.raw(), at)
    net::listen(listener.raw(), 2)
    var client = net::open(net::Family::Unix, net::Kind::Stream)
    var lsrc = poll::Source()
    var csrc = poll::Source()
    var accepting = poll::Op()
    var connecting = poll::Op()
    var peer: OsAddr
    var peer_space = peer.space()
    unsafe p.attach(&lsrc, listener.raw(), 1)
    unsafe p.attach(&csrc, client.raw(), 2)
    unsafe p.submit_accept(&lsrc, &accepting, &peer_space)
    unsafe p.submit_connect(&csrc, &connecting, at.bytes())
    for var i: usize = 0; i < 6; ++i {
        t[i] = Tally()
    }

    if !gather(&p, &t, 2) { return 31 }
    if t[1].finished != 1 || t[2].finished != 1 { return 32 + (t[1].failed + 2 * t[2].failed) as i32 }
    const taken? = accepting.take_socket()
    if taken == null { return 36 }
    var server = unsafe net::Socket::adopt(taken)
    var ssrc = poll::Source()
    var receiving = poll::Op()
    var storage: [u8; 8]
    var buf: [u8;] = storage[0..8]
    unsafe p.attach(&ssrc, server.raw(), 3)
    unsafe p.submit_recv(&ssrc, &receiving, &buf)
    if net::send(client.raw(), b"unix") != 4 { return 37 }
    if !gather(&p, &t, 1) { return 38 }
    if t[3].bytes != 4 || storage[3] != 0x78 { return 39 }
    unsafe p.detach(&ssrc)
    unsafe p.detach(&csrc)
    unsafe p.detach(&lsrc)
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
// The first run takes io_uring when this machine's kernel has it and no
// sandbox forbids it, else the probe answers no and the same cases run on
// epoll; the second run is epoll by the test hook.
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe %t.epoll.exe %t.sock %t.epoll.sock
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys -DKAIRO_SYS_TEST %s -o %t.exe
// RUN: %t.exe %t.sock | %FileCheck --check-prefix=ANY %s
// RUN: %kairo --sys-dir %t.sys -DKAIRO_SYS_TEST -DPOLL_EPOLL %s -o %t.epoll.exe
// RUN: %t.epoll.exe %t.epoll.sock | %FileCheck --check-prefix=EPOLL %s
// ANY: backend: {{io_uring|epoll}}
// ANY-NEXT: ok
// EPOLL: backend: epoll
// EPOLL-NEXT: ok
