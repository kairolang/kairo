// A file that imports only std::os, with no ffi import of its own, reaches
// a constant, a type and a function of the OS module for its target. Every
// name std::os exports is a Kairo declaration, so a layer above it (and its
// importers) never needs the C headers std::os is built on.

import std::os

fn main() -> i32 {
    eval if defined!(__linux__) {
        var ts: os::linux::sys::KernelTimespec
        if os::linux::sys::clock_gettime(os::linux::sys::CLOCK_MONOTONIC, unsafe &ts) != 0 { return 1 }
        if ts.tv_sec < 0 || ts.tv_nsec < 0 || ts.tv_nsec >= 1000000000 { return 2 }
        if os::linux::sys::close(-1) != -(os::linux::sys::EBADF as isize) { return 3 }
        var set: os::linux::libc::SigSet
        if os::linux::libc::sigemptyset(unsafe &set) != 0 { return 4 }
        if os::linux::libc::isatty(-1) != 0 || os::linux::libc::err() != os::linux::libc::EBADF { return 5 }
    }
    eval if defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
        var ts: os::posix::types::Timespec
        if os::posix::libc::clock_gettime(os::posix::consts::CLOCK_MONOTONIC, unsafe &ts) != 0 { return 11 }
        if os::posix::libc::isatty(-1) != 0 || os::posix::libc::err() != os::posix::consts::EBADF { return 12 }
    }
    eval if defined!(__APPLE__) {
        // darwin declares no types of its own: its kevent takes posix's
        var ev: os::posix::types::Kevent
        var now: os::posix::types::Timespec
        now.tv_sec = 0
        now.tv_nsec = 0
        var kq = os::posix::libc::kqueue()
        if kq < 0 || os::darwin::libc::kevent(kq, &null, 0, unsafe &ev, 1, unsafe &now) != 0 { return 21 }
        os::posix::libc::close(kq)
        var buf: [u8; 16]
        if os::darwin::libc::getentropy(unsafe &buf[0], 16) != 0 { return 22 }
        if os::darwin::consts::F_FULLFSYNC == 0 { return 23 }
    }
    eval if defined!(__FreeBSD__) {
        var set: os::freebsd::types::CpuSet
        os::freebsd::types::cpu_zero(unsafe &set)
        os::freebsd::types::cpu_set(0, unsafe &set)
        if os::freebsd::types::cpu_count(unsafe &set) != 1 { return 31 }
        var buf: [u8; 16]
        if os::freebsd::libc::getrandom(unsafe &buf[0], 16, os::freebsd::consts::GRND_NONBLOCK) != 16 { return 32 }
    }
    eval if defined!(__NetBSD__) {
        // netbsd declares no types of its own: its kevent takes posix's
        var ev: os::posix::types::Kevent
        var now: os::posix::types::Timespec
        now.tv_sec = 0
        now.tv_nsec = 0
        var kq = os::posix::libc::kqueue()
        if kq < 0 || os::netbsd::libc::kevent(kq, &null, 0, unsafe &ev, 1, unsafe &now) != 0 { return 41 }
        os::posix::libc::close(kq)
        var buf: [u8; 16]
        if os::netbsd::libc::getrandom(unsafe &buf[0], 16, os::netbsd::consts::GRND_NONBLOCK) != 16 { return 42 }
    }
    eval if defined!(_WIN32) {
        var count: os::windows::types::LARGE_INTEGER
        if os::windows::sys::QueryPerformanceCounter(unsafe &count) == 0 { return 51 }
        if os::windows::sys::CloseHandle(&null) != 0 { return 52 }
        if os::windows::sys::GetLastError() != os::windows::consts::ERROR_INVALID_HANDLE { return 53 }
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
