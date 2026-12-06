// A file that imports only os, with no ffi import of its own, reaches
// a constant, a type and a function of the OS module for its target. Every
// name os exports is a Kairo declaration, so a layer above it (and its
// importers) never needs the C headers os is built on.

import os

fn main() -> i32 {
    eval if defined!(__linux__) {
        var ts: os::linux::KernelTimespec
        if os::linux::clock_gettime(os::linux::CLOCK_MONOTONIC, unsafe &ts) != 0 { return 1 }
        if ts.tv_sec < 0 || ts.tv_nsec < 0 || ts.tv_nsec >= 1000000000 { return 2 }
        if os::linux::close(-1) != -(os::linux::EBADF as isize) { return 3 }
        var set: os::linux::SigSet
        if os::linux::sigemptyset(unsafe &set) != 0 { return 4 }
        if os::linux::isatty(-1) != 0 || os::linux::err() != os::linux::EBADF { return 5 }
    }
    eval if defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
        var ts: os::posix::Timespec
        if os::posix::clock_gettime(os::posix::CLOCK_MONOTONIC, unsafe &ts) != 0 { return 11 }
        if os::posix::isatty(-1) != 0 || os::posix::err() != os::posix::EBADF { return 12 }
    }
    eval if defined!(__APPLE__) {
        // darwin declares no types of its own: its kevent takes posix's
        var ev: os::posix::Kevent
        var now: os::posix::Timespec
        now.tv_sec = 0
        now.tv_nsec = 0
        var kq = os::posix::kqueue()
        if kq < 0 || os::darwin::kevent(kq, &null, 0, unsafe &ev, 1, unsafe &now) != 0 { return 21 }
        os::posix::close(kq)
        var buf: [u8; 16]
        if os::darwin::getentropy(unsafe &buf[0], 16) != 0 { return 22 }
        if os::darwin::F_FULLFSYNC == 0 { return 23 }
    }
    eval if defined!(__FreeBSD__) {
        var set: os::freebsd::CpuSet
        os::freebsd::cpu_zero(unsafe &set)
        os::freebsd::cpu_set(0, unsafe &set)
        if os::freebsd::cpu_count(unsafe &set) != 1 { return 31 }
        var buf: [u8; 16]
        if os::freebsd::getrandom(unsafe &buf[0], 16, os::freebsd::GRND_NONBLOCK) != 16 { return 32 }
    }
    eval if defined!(__NetBSD__) {
        // netbsd declares no types of its own: its kevent takes posix's
        var ev: os::posix::Kevent
        var now: os::posix::Timespec
        now.tv_sec = 0
        now.tv_nsec = 0
        var kq = os::posix::kqueue()
        if kq < 0 || os::netbsd::kevent(kq, &null, 0, unsafe &ev, 1, unsafe &now) != 0 { return 41 }
        os::posix::close(kq)
        var buf: [u8; 16]
        if os::netbsd::getrandom(unsafe &buf[0], 16, os::netbsd::GRND_NONBLOCK) != 16 { return 42 }
    }
    eval if defined!(_WIN32) {
        var count: os::windows::LARGE_INTEGER
        if os::windows::QueryPerformanceCounter(unsafe &count) == 0 { return 51 }
        if os::windows::CloseHandle(&null) != 0 { return 52 }
        if os::windows::GetLastError() != os::windows::ERROR_INVALID_HANDLE { return 53 }
    }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
// RUN: %if sysroot-x86_64-macosx %{ %kairo %s --type-check-only --target x86_64-apple-macosx %}
// RUN: %if sysroot-arm64-macosx %{ %kairo %s --type-check-only --target arm64-apple-macosx %}
// RUN: %if sysroot-x86_64-freebsd %{ %kairo %s --type-check-only --target x86_64-unknown-freebsd %}
// RUN: %if sysroot-aarch64-freebsd %{ %kairo %s --type-check-only --target aarch64-unknown-freebsd %}
// RUN: %if sysroot-x86_64-netbsd %{ %kairo %s --type-check-only --target x86_64-unknown-netbsd %}
// RUN: %if sysroot-x86_64-windows-msvc %{ %kairo %s --type-check-only --target x86_64-windows-msvc %}
// RUN: %if sysroot-i686-windows-msvc %{ %kairo %s --type-check-only --target i686-windows-msvc %}
// RUN: %if sysroot-aarch64-windows-msvc %{ %kairo %s --type-check-only --target aarch64-windows-msvc %}
// RUN: %if sysroot-x86_64-windows-gnu %{ %kairo %s --type-check-only --target x86_64-windows-gnu %}
// RUN: %if sysroot-i686-windows-gnu %{ %kairo %s --type-check-only --target i686-windows-gnu %}
// RUN: %if sysroot-aarch64-windows-gnu %{ %kairo %s --type-check-only --target aarch64-windows-gnu %}
// RUN: %if sysroot-armv7-windows-gnu %{ %kairo %s --type-check-only --target armv7-windows-gnu %}
