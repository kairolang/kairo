// sys::net on UEFI firmware with the network stack, over QEMU's user-mode
// network (uefi_net_run.py): a TCP echo and a UDP round trip over IPv6 to
// the host's servers on ::1 (fec0::2 from the guest), and a close that ends
// as soon as the peer has closed its side, on IPv4 and IPv6, with and
// without TCP_NODELAY. The stack signals a close at TCP_CLOSED, after
// TIME_WAIT unless the instance turns TIME_WAIT off, and the backend gives
// a close one second before it resets the connection.

import os::uefi::misc::EfiResetShutdown
import os::uefi::misc as efi_misc
import os::uefi::tcp6 as t6
import os::uefi::uefispec::ByProtocol
import os::uefi::uefibasetype::{EFI_HANDLE, EFI_STATUS, EFI_SUCCESS}
import os::uefi::uefispec::EFI_SYSTEM_TABLE
import sys::error::*
import sys::fs
import sys::handle
import sys::net
import sys::net::OsAddr
import sys::net::SocketAddr
import sys::os_str::*
import sys::time

fn say(const s: string) {
    var line = s.copy()
    line.push_string("\n")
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
    want.push_string("=")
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

fn host4(port: u16) -> OsAddr {
    return OsAddr::of(SocketAddr::V4 { ip: net::Ipv4 { bits: 0x0A000202 }, port: port })
}

// fec0::2, the host as slirp's IPv6 network shows it
fn host6(port: u16) -> OsAddr {
    return OsAddr::of(SocketAddr::V6 { ip: net::Ipv6 { hi: 0xFEC0000000000000, lo: 2 }, port: port, flow: 0, scope: 0 })
}

// an echo exchange, then a close timed: under half a second is a close that
// waited for the peer's FIN and nothing more
fn echo_close(v6: bool, nodelay: bool, port: u16) panic(NetError!) -> string {
    var storage: [u8; 16]
    var c = net::open(if v6 => net::Family::V6 else => net::Family::V4, net::Kind::Stream)
    if nodelay {
        net::set_nodelay(c.raw(), true)
    }

    net::connect(c.raw(), if v6 => host6(port) else => host4(port))
    net::send(c.raw(), b"hello")
    var got: usize = 0
    while got < 5 {
        var tail: [u8;] = storage[got..16]
        got += net::recv(c.raw(), &tail)
    }

    const start = time::monotonic_ns()
    net::close(c)
    const fast = time::monotonic_ns() - start < 500000000
    return f"{text(storage[0..5])}, close fast: {fast}"
}

fn check() panic(NetError!, FsError!) {
    var cfgfile = fs::open(OsStr::of("/net.cfg"), fs::OpenOptions { read: true })
    var storage: [u8; 64]
    var buf: [u8;] = storage[0..64]
    const n = handle::read(cfgfile.raw(), &buf)
    const cfg = text(buf[0..n])
    const tcp = number(cfg, "tcp")
    const tcp6 = number(cfg, "tcp6")
    const udp6 = number(cfg, "udp6")
    say(f"config read: {tcp != 0 && tcp6 != 0 && udp6 != 0}")
    say(f"tcp4: {echo_close(false, false, tcp)}")
    say(f"tcp4 nodelay: {echo_close(false, true, tcp)}")
    say(f"tcp6: {echo_close(true, false, tcp6)}")
    say(f"tcp6 nodelay: {echo_close(true, true, tcp6)}")

    var u = net::open(net::Family::V6, net::Kind::Datagram)
    net::send_to(u.raw(), b"datagram", host6(udp6))
    var from: OsAddr
    var small: [u8;] = storage[0..32]
    const m = net::recv_from(u.raw(), &small, &from)
    say(f"udp6 echo: {text(small[0..m])} from the host: {from.to_string() == host6(udp6).to_string()}")
}

// The firmware's IPv6 is given fec0::15/64 by hand, as an interface set up
// in the firmware's own configuration would be: the stack solicits routers
// only from the unspecified address, which QEMU's user network does not
// answer, so automatic configuration never completes there.
fn manual6(st: unsafe *EFI_SYSTEM_TABLE) -> bool {
    var guid = t6::EFI_TCP6_SERVICE_BINDING_PROTOCOL_GUID
    var cg = efi_misc::EFI_IP6_CONFIG_PROTOCOL_GUID
    var n: u64 = 0
    var list: unsafe *unsafe *void = &null
    var cpv: unsafe *void = &null
    unsafe {
        const unsafe *b = st->BootServices
        b->LocateHandleBuffer(ByProtocol, unsafe &guid, &null, unsafe &n, unsafe &list)
        if n == 0 {
            return false
        }

        b->HandleProtocol(*list, unsafe &cg, unsafe &cpv)
        const unsafe *cp = (cpv as unsafe *efi_misc::EFI_IP6_CONFIG_PROTOCOL)
        if cp == &null {
            return false
        }

        var man: efi_misc::EFI_IP6_CONFIG_MANUAL_ADDRESS
        for var i: usize = 0; i < 16; ++i {
            man.Address.Addr[i] = 0
        }

        man.Address.Addr[0] = 0xFE
        man.Address.Addr[1] = 0xC0
        man.Address.Addr[15] = 0x15
        man.IsAnycast = 0
        man.PrefixLength = 64
        const r = cp->SetData(cp, efi_misc::Ip6ConfigDataTypeManualAddress, sizeof efi_misc::EFI_IP6_CONFIG_MANUAL_ADDRESS as u64, unsafe (&man as unsafe *void))
        return (r as u64) == 0 || (r as u64 & 0xff) == 6
    }
}

fn why(e: IoError) {
    say(f"failed: IoError {e.kind as u8} {e.code}")
}

ffi "c" fn efi_main(image: EFI_HANDLE, st: unsafe *EFI_SYSTEM_TABLE) -> EFI_STATUS {
    say(f"manual IPv6 address set: {manual6(st)}")
    try {
        check()
        say("net done")
    } catch e: IoError {
        why(e)
    } catch e: TimedOut {
        say("failed: TimedOut")
    } catch e: ConnectionRefused {
        say("failed: ConnectionRefused")
    } catch e: Unsupported {
        say("failed: Unsupported")
    } catch {
        say("failed")
    }

    unsafe {
        st->RuntimeServices->ResetSystem(EfiResetShutdown, EFI_SUCCESS, 0, &null)
    }
    return EFI_SUCCESS
}

// CHECK: manual IPv6 address set: true
// CHECK-NEXT: config read: true
// CHECK-NEXT: tcp4: hello, close fast: true
// CHECK-NEXT: tcp4 nodelay: hello, close fast: true
// CHECK-NEXT: tcp6: hello, close fast: true
// CHECK-NEXT: tcp6 nodelay: hello, close fast: true
// CHECK-NEXT: udp6 echo: datagram from the host: true
// CHECK-NEXT: net done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi, uefi-net-x86_64
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s --target=x86_64-unknown-uefi -o %t.efi
// RUN: %uefi_net_run x86_64 %t.efi | %FileCheck %s
