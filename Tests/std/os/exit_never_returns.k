// The calls that end the process are declared `-> !`: a path that ends in one
// never returns, so a function whose other paths return needs nothing after it.
// Type-checked per OS; nothing runs, since every such call ends the test.
//
// RUN: %kairo %s --type-check-only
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

import std::os

fn or_exit(x: i32) -> i32 {
    if x > 0 {
        return x
    }

    eval if defined!(__linux__) {
        os::linux::libc::exit(1)
    }

    eval if defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
        os::posix::libc::exit(1)
    }

    eval if defined!(_WIN32) {
        os::windows::crt::exit(1)
    }
}

fn or_exit_now(x: i32) -> i32 {
    if x > 0 {
        return x
    }

    eval if defined!(__linux__) {
        os::linux::libc::exit_now(1)
    }

    eval if defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
        os::posix::libc::exit_now(1)
    }

    eval if defined!(_WIN32) {
        os::windows::sys::ExitProcess(1)
    }
}

fn or_abort(x: i32) -> i32 {
    if x > 0 {
        return x
    }

    eval if defined!(__linux__) {
        os::linux::libc::abort()
    }

    eval if defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
        os::posix::libc::abort()
    }

    eval if defined!(_WIN32) {
        os::windows::crt::exit(3)
    }
}

fn main() -> i32 {
    return or_exit(1) + or_exit_now(1) + or_abort(1) - 3
}
