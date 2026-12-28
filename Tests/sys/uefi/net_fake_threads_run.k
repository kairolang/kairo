// A socket closed in one thread while others are blocked in a receive and an
// accept on it: their calls end with ConnectionAborted, the close waits for
// them, and a socket opened right after is not the one they were using.

import os::uefi::misc::EfiResetShutdown
import os::uefi::uefibasetype::{EFI_HANDLE, EFI_STATUS, EFI_SUCCESS}
import os::uefi::uefibasetype as efi_base
import os::uefi::uefispec::EFI_SYSTEM_TABLE
import self::inputs::fakenet
import sys::error::*
import sys::handle
import sys::net
import sys::net::OsAddr
import sys::net::SocketAddr
import sys::os_str::*
import sys::osthread
import sys::time

// what each thread saw: 0 nothing yet, 1 it got an answer, 2 ConnectionAborted, 3 another error
var seen_recv:   u32 = 0
var seen_accept: u32 = 0
var started:     u32 = 0
var rx_handle:   isize = 0
var ls_handle:   isize = 0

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

fn recv_thread(arg: unsafe *void) unsafe {
    __builtin_atomic_store(&started, 1, MemoryOrder::Release)
    var storage: [u8; 8]
    var buf: [u8;] = storage[0..8]
    var verdict: u32 = 1
    try {
        net::recv(handle::RawHandle { value: rx_handle }, &buf)
    } catch e: IoError {
        verdict = if e.kind == ErrorKind::ConnectionAborted => 2 else => 3
    } catch {
        verdict = 3
    }

    __builtin_atomic_store(&seen_recv, verdict, MemoryOrder::Release)
}

fn accept_thread(arg: unsafe *void) unsafe {
    var peer: OsAddr
    var verdict: u32 = 1
    try {
        net::accept(handle::RawHandle { value: ls_handle }, &peer)
    } catch e: IoError {
        verdict = if e.kind == ErrorKind::ConnectionAborted => 2 else => 3
    } catch {
        verdict = 3
    }

    __builtin_atomic_store(&seen_accept, verdict, MemoryOrder::Release)
}

fn check() panic(NetError!, SpawnError!) {
    // what a reset says to a call it ends is not what the threads must report
    fakenet::set_abort_status(efi_base::EFI_DEVICE_ERROR)
    var l = net::open(net::Family::V4, net::Kind::Stream)
    net::bind(l.raw(), addr("0.0.0.0:7700"))
    net::listen(l.raw(), 2)
    var c = net::open(net::Family::V4, net::Kind::Stream)
    net::connect(c.raw(), addr("10.0.2.15:7700"))
    var peer: OsAddr
    var s = net::accept(l.raw(), &peer)
    var l2 = net::open(net::Family::V4, net::Kind::Stream)
    net::bind(l2.raw(), addr("0.0.0.0:7701"))
    net::listen(l2.raw(), 2)
    rx_handle = s.raw().value
    ls_handle = l2.raw().value
    var t1 = unsafe osthread::create(recv_thread, &null, osthread::Options {})
    var t2 = unsafe osthread::create(accept_thread, &null, osthread::Options {})
    // both threads get to block before the sockets go
    for var i: i32 = 0; i < 20; ++i {
        time::sleep_ns(2000000)
    }

    say(f"before the close: recv {__builtin_atomic_load(const &seen_recv, MemoryOrder::Acquire)}, accept {__builtin_atomic_load(const &seen_accept, MemoryOrder::Acquire)}")
    net::close(s)
    net::close(l2)
    // a socket opened now takes the record the closed one had
    var other = net::open(net::Family::V4, net::Kind::Stream)
    osthread::join(t1)
    osthread::join(t2)
    say(f"after the close: recv {__builtin_atomic_load(const &seen_recv, MemoryOrder::Acquire)}, accept {__builtin_atomic_load(const &seen_accept, MemoryOrder::Acquire)}")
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
        say("threads done")
    } catch {
        say("failed")
    }

    unsafe {
        st->RuntimeServices->ResetSystem(EfiResetShutdown, EFI_SUCCESS, 0, &null)
    }
    return EFI_SUCCESS
}

// CHECK: before the close: recv 0, accept 0
// CHECK-NEXT: after the close: recv 2, accept 2
// CHECK-NEXT: contract breaks: 0
// CHECK-NEXT: threads done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi | %FileCheck %s %}
