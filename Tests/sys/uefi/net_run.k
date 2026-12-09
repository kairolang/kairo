// sys::net and sys::poll on UEFI firmware that has the network stack, over
// QEMU's user-mode network (uefi_net_run.py): a TCP echo to a server on the
// host, a UDP round trip, a lookup through the network's DNS, a listener the
// host connects to, and two UDP sockets read through one poller. Runs only
// where KAIRO_UEFI_NET names the arch: the distributions' OVMF has no stack
// (net_nostack_run.k is the test for that).

import os::uefi::misc::EfiResetShutdown
import os::uefi::uefibasetype::{EFI_HANDLE, EFI_STATUS, EFI_SUCCESS}
import os::uefi::uefispec::EFI_SYSTEM_TABLE
import sys::error::*
import sys::fs
import sys::handle
import sys::net
import sys::net::OsAddr
import sys::net::SocketAddr
import sys::os_str::*
import sys::poll
import sys::poll::Completion

fn say(const s: string) {
    var line = s.copy()
    line.push_str("\n")
    try {
        handle::write(handle::stdout(), OsStr::of(line).bytes())
    } catch {
    }
}

fn text(const b: [const u8;]) -> string {
    return string::from_utf8(b) ?? "?"
}

// the number after `key=` in the config text
fn number(const cfg: string, const key: string) -> u16 {
    var want = key.copy()
    want.push_str("=")
    const bytes = cfg.bytes()
    const k = want.bytes()
    var at: usize = 0
    while at + k.size() <= bytes.size() {
        var same = true
        for var i: usize = 0; i < k.size(); ++i {
            if bytes[at + i] != k[i] {
                same = false
            }
        }

        if same {
            var v: u32 = 0
            var i = at + k.size()
            while i < bytes.size() && bytes[i] >= 0x30 && bytes[i] <= 0x39 {
                v = v * 10 + (bytes[i] - 0x30) as u32
                ++i
            }

            return v as u16
        }

        ++at
    }

    return 0
}

fn host(port: u16) -> OsAddr {
    return OsAddr::of(SocketAddr::V4 { ip: net::Ipv4 { bits: 0x0A000202 }, port: port })
}

fn gather(@inout p: poll::Poller, want: usize) panic(NetError!) -> usize {
    var got: [Completion] = []
    var seen: usize = 0
    var total: usize = 0
    for var round: i32 = 0; round < 200 && seen < want; ++round {
        p.wait(&got, 50000000)
        for const done in got {
            seen += 1
            match done {
                case .Finished(const key, const token, const bytes) { total += bytes }
                case .Failed(const key, const token, const error) {}
                case .Cancelled(const key, const token) {}
                case .ChildExited(const key) {}
            }
        }
    }

    return total
}

fn check() panic(NetError!, FsError!) {
    var cfgfile = fs::open(OsStr::of("/net.cfg"), fs::OpenOptions { read: true })
    var storage: [u8; 64]
    var buf: [u8;] = storage[0..64]
    const n = handle::read(cfgfile.raw(), &buf)
    const cfg = text(buf[0..n])
    const tcp = number(cfg, "tcp")
    const udp = number(cfg, "udp")
    say(f"config read: {tcp != 0 && udp != 0}")

    var c = net::open(net::Family::V4, net::Kind::Stream)
    net::connect(c.raw(), host(tcp))
    net::send(c.raw(), b"hello")
    var got: usize = 0
    while got < 5 {
        var tail: [u8;] = storage[got..16]
        got += net::recv(c.raw(), &tail)
    }

    say(f"tcp echo: {text(storage[0..5])}")
    net::close(c)

    var u = net::open(net::Family::V4, net::Kind::Datagram)
    net::send_to(u.raw(), b"datagram", host(udp))
    var from: OsAddr
    var small: [u8;] = storage[0..32]
    const m = net::recv_from(u.raw(), &small, &from)
    say(f"udp echo: {text(small[0..m])} from the host: {from.to_string() == host(udp).to_string()}")

    const names = net::lookup("localhost", 80)
    say(f"lookup: {names.size() > 0}")

    var u2 = net::open(net::Family::V4, net::Kind::Datagram)
    var p = poll::Poller::create()
    var s1 = poll::Source()
    var s2 = poll::Source()
    unsafe p.attach(&s1, u.raw(), 1)
    unsafe p.attach(&s2, u2.raw(), 2)
    var r1 = poll::Op()
    var r2 = poll::Op()
    var b1: [u8;] = storage[0..16]
    var b2: [u8;] = storage[16..32]
    unsafe p.submit_recv(&s1, &r1, &b1)
    unsafe p.submit_recv(&s2, &r2, &b2)
    net::send_to(u.raw(), b"one", host(udp))
    net::send_to(u2.raw(), b"two", host(udp))
    say(f"poll read {gather(&p, 2)} bytes from two sockets")
    unsafe p.detach(&s1)
    unsafe p.detach(&s2)

    var l = net::open(net::Family::V4, net::Kind::Stream)
    net::bind(l.raw(), OsAddr::of(SocketAddr::V4 { ip: net::Ipv4 { bits: 0 }, port: 7000 }))
    net::listen(l.raw(), 4)
    say("listening")
    var peer: OsAddr
    var s = net::accept(l.raw(), &peer)
    var ping: [u8;] = storage[0..16]
    const k = net::recv(s.raw(), &ping)
    say(f"listener got {text(ping[0..k])}")
    net::send(s.raw(), b"pong")
}

ffi "c" fn efi_main(image: EFI_HANDLE, st: unsafe *EFI_SYSTEM_TABLE) -> EFI_STATUS {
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

// CHECK: config read: true
// CHECK-NEXT: tcp echo: hello
// CHECK-NEXT: udp echo: datagram from the host: true
// CHECK-NEXT: lookup: true
// CHECK-NEXT: poll read 6 bytes from two sockets
// CHECK-NEXT: listening
// CHECK-NEXT: listener got ping
// CHECK-NEXT: net done
// CHECK: host: pong

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi, uefi-net-x86_64
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s --target=x86_64-unknown-uefi -o %t.efi
// RUN: %uefi_net_run x86_64 %t.efi | %FileCheck %s
