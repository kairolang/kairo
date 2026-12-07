// A file that imports only os, with no ffi import of its own, reaches
// a constant, a type and a function of the OS module for its target. Every
// name os exports is a Kairo declaration, so a layer above it (and its
// importers) never needs the C headers os is built on.

eval if defined!(__APPLE__) {
    import os::darwin::fcntl as darwin_fcntl
    import os::darwin::libc as darwin_libc
}
eval if defined!(__FreeBSD__) {
    import os::freebsd::libc as freebsd_libc
    import os::freebsd::misc as freebsd_misc
    import os::freebsd::types as freebsd_types
}
eval if defined!(__linux__) {
    import os::linux::sys as linux_sys
    import os::linux::types as linux_types
}
eval if defined!(__NetBSD__) {
    import os::netbsd::libc as netbsd_libc
    import os::netbsd::misc as netbsd_misc
}
eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
    import os::posix::libc as posix_libc
    import os::posix::misc as posix_misc
    import os::posix::types as posix_types
}
eval if defined!(_WIN32) {
    import os::windows::sys as windows_sys
    import os::windows::types as windows_types
    import os::windows::winerror_error as windows_winerror_error
}

fn main() -> i32 {
    eval if defined!(__linux__) {
        var ts: linux_types::KernelTimespec
        if unsafe linux_sys::clock_gettime(posix_misc::CLOCK_MONOTONIC, unsafe &ts) != 0 { return 1 }
        if ts.tv_sec < 0 || ts.tv_nsec < 0 || ts.tv_nsec >= 1000000000 { return 2 }
        if unsafe linux_sys::close(-1) != -(posix_errno::EBADF as isize) { return 3 }
        var set: posix_types::SigSet
        if unsafe posix_libc::sigemptyset(unsafe &set) != 0 { return 4 }
        if posix_libc::isatty(-1) != 0 || posix_libc::err() != posix_errno::EBADF { return 5 }
    }
    eval if defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
        var ts: posix_types::Timespec
        if unsafe posix_libc::clock_gettime(posix_misc::CLOCK_MONOTONIC, unsafe &ts) != 0 { return 11 }
        if posix_libc::isatty(-1) != 0 || posix_libc::err() != posix_errno::EBADF { return 12 }
    }
    eval if defined!(__APPLE__) {
        // kevent and its type are darwin's own
        var ev: darwin_libc::Kevent
        var now: posix_types::Timespec
        now.tv_sec = 0
        now.tv_nsec = 0
        var kq = darwin_libc::kqueue()
        if kq < 0 || unsafe darwin_libc::kevent(kq, &null, 0, unsafe &ev, 1, unsafe &now) != 0 { return 21 }
        posix_libc::close(kq)
        var buf: [u8; 16]
        if unsafe darwin_libc::getentropy(unsafe &buf[0], 16) != 0 { return 22 }
        if darwin_fcntl::F_FULLFSYNC == 0 { return 23 }
    }
    eval if defined!(__FreeBSD__) {
        var set: freebsd_types::CpuSet
        unsafe freebsd_types::cpu_zero(unsafe &set)
        unsafe freebsd_types::cpu_set(0, unsafe &set)
        if unsafe freebsd_types::cpu_count(unsafe &set) != 1 { return 31 }
        var buf: [u8; 16]
        if unsafe freebsd_libc::getrandom(unsafe &buf[0], 16, freebsd_misc::GRND_NONBLOCK) != 16 { return 32 }
    }
    eval if defined!(__NetBSD__) {
        // netbsd declares no types of its own: its kevent takes posix's
        var ev: netbsd_libc::Kevent
        var now: posix_types::Timespec
        now.tv_sec = 0
        now.tv_nsec = 0
        var kq = netbsd_libc::kqueue()
        if kq < 0 || unsafe netbsd_libc::kevent(kq, &null, 0, unsafe &ev, 1, unsafe &now) != 0 { return 41 }
        posix_libc::close(kq)
        var buf: [u8; 16]
        if unsafe netbsd_libc::getrandom(unsafe &buf[0], 16, netbsd_misc::GRND_NONBLOCK) != 16 { return 42 }
    }
    eval if defined!(_WIN32) {
        var count: windows_types::LARGE_INTEGER
        if unsafe windows_sys::QueryPerformanceCounter(unsafe &count) == 0 { return 51 }
        if windows_sys::CloseHandle(&null) != 0 { return 52 }
        if windows_sys::GetLastError() != windows_winerror_error::ERROR_INVALID_HANDLE { return 53 }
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
