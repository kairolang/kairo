// On firmware with no network stack (OVMF as the distributions build it has
// the virtio network card's driver and none of MNP, IP4, TCP4, UDP4 or DNS4),
// a socket can be made and nothing that needs the stack works: a connect or
// a lookup raises Unsupported, a run-time state of the machine and not a
// crash.

import os::uefi::misc::EfiResetShutdown
import os::uefi::uefibasetype::{EFI_HANDLE, EFI_STATUS, EFI_SUCCESS}
import os::uefi::uefispec::EFI_SYSTEM_TABLE
import sys::error::*
import sys::handle
import sys::net
import sys::net::OsAddr
import sys::net::SocketAddr
import sys::os_str::*

fn say(const s: string) {
    var line = s.copy()
    line.push_str("\n")
    try {
        handle::write(handle::stdout(), OsStr::of(line).bytes())
    } catch {
    }
}

fn check() panic(NetError!) {
    var s = net::open(net::Family::V4, net::Kind::Stream)
    say("opened")
    const to? = SocketAddr::parse("10.0.2.2:7")
    try {
        net::connect(s.raw(), OsAddr::of(to ?? SocketAddr::V4 { ip: net::Ipv4 { bits: 0 }, port: 0 }))
        say("connect: no error")
    } catch e: Unsupported {
        say("connect: Unsupported")
    }

    try {
        const found = net::lookup("example.org", 80)
        say(f"lookup: {found.size()}")
    } catch e: Unsupported {
        say("lookup: Unsupported")
    }

    var u = net::open(net::Family::V4, net::Kind::Datagram)
    try {
        net::bind(u.raw(), OsAddr::of(to ?? SocketAddr::V4 { ip: net::Ipv4 { bits: 0 }, port: 0 }))
        say("bind: no error")
    } catch e: Unsupported {
        say("bind: Unsupported")
    }

    try {
        net::open(net::Family::Unix, net::Kind::Stream)
        say("unix: no error")
    } catch e: Unsupported {
        say("unix: Unsupported")
    }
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

// CHECK: opened
// CHECK-NEXT: connect: Unsupported
// CHECK-NEXT: lookup: Unsupported
// CHECK-NEXT: bind: Unsupported
// CHECK-NEXT: unix: Unsupported
// CHECK-NEXT: net done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// UNSUPPORTED: uefi-net-x86_64
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --netdev user | %FileCheck %s %}
