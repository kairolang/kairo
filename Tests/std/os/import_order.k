// std::os type-checks with std::io and std::env imported before it, on every
// target with a sysroot. Their headers reach some of the libc types std::os
// names (musl declares them all in one shared header), and the copy reached
// first is outside std::os's header, so std::os names those types through its
// own shim.
//
// RUN: %kairo --type-check-only %s
// RUN: %if sysroot-i686-linux-musl %{ %kairo --type-check-only --target=i686-linux-musl %s %}
// RUN: %if sysroot-i686-linux-gnu %{ %kairo --type-check-only --target=i686-linux-gnu %s %}
// RUN: %if sysroot-x86_64-linux-gnu %{ %kairo --type-check-only --target=x86_64-linux-gnu %s %}
// RUN: %if sysroot-aarch64-linux-musl %{ %kairo --type-check-only --target=aarch64-linux-musl %s %}
// RUN: %if sysroot-aarch64_be-linux-musl %{ %kairo --type-check-only --target=aarch64_be-linux-musl %s %}
// RUN: %if sysroot-armv6-linux-musl %{ %kairo --type-check-only --target=armv6-linux-musl %s %}
// RUN: %if sysroot-armv7-linux-musl %{ %kairo --type-check-only --target=armv7-linux-musl %s %}
// RUN: %if sysroot-thumbv7-linux-musl %{ %kairo --type-check-only --target=thumbv7-linux-musl %s %}
// RUN: %if sysroot-riscv32-linux-musl %{ %kairo --type-check-only --target=riscv32-linux-musl %s %}
// RUN: %if sysroot-riscv64-linux-musl %{ %kairo --type-check-only --target=riscv64-linux-musl %s %}
// RUN: %if sysroot-loongarch64-linux-musl %{ %kairo --type-check-only --target=loongarch64-linux-musl %s %}
// RUN: %if sysroot-powerpc-linux-musl %{ %kairo --type-check-only --target=powerpc-linux-musl %s %}
// RUN: %if sysroot-powerpc64-linux-musl %{ %kairo --type-check-only --target=powerpc64-linux-musl %s %}
// RUN: %if sysroot-powerpc64le-linux-musl %{ %kairo --type-check-only --target=powerpc64le-linux-musl %s %}
// RUN: %if sysroot-s390x-linux-musl %{ %kairo --type-check-only --target=s390x-linux-musl %s %}
// RUN: %if sysroot-mips-linux-musl %{ %kairo --type-check-only --target=mips-linux-musl %s %}
// RUN: %if sysroot-mipsel-linux-musl %{ %kairo --type-check-only --target=mipsel-linux-musl %s %}
// RUN: %if sysroot-mips64-linux-musl %{ %kairo --type-check-only --target=mips64-linux-musl %s %}
// RUN: %if sysroot-mips64el-linux-musl %{ %kairo --type-check-only --target=mips64el-linux-musl %s %}
// RUN: %if sysroot-x86_64-macosx %{ %kairo --type-check-only --target=x86_64-apple-macosx %s %}
// RUN: %if sysroot-arm64-macosx %{ %kairo --type-check-only --target=arm64-apple-macosx %s %}
// RUN: %if sysroot-x86_64-freebsd %{ %kairo --type-check-only --target=x86_64-unknown-freebsd %s %}
// RUN: %if sysroot-aarch64-freebsd %{ %kairo --type-check-only --target=aarch64-unknown-freebsd %s %}
// RUN: %if sysroot-x86_64-netbsd %{ %kairo --type-check-only --target=x86_64-unknown-netbsd %s %}
// RUN: %if sysroot-x86_64-windows-msvc %{ %kairo --type-check-only --target=x86_64-windows-msvc %s %}
// RUN: %if sysroot-i686-windows-msvc %{ %kairo --type-check-only --target=i686-windows-msvc %s %}
// RUN: %if sysroot-aarch64-windows-msvc %{ %kairo --type-check-only --target=aarch64-windows-msvc %s %}
// RUN: %if sysroot-x86_64-windows-gnu %{ %kairo --type-check-only --target=x86_64-windows-gnu %s %}
// RUN: %if sysroot-i686-windows-gnu %{ %kairo --type-check-only --target=i686-windows-gnu %s %}
// RUN: %if sysroot-aarch64-windows-gnu %{ %kairo --type-check-only --target=aarch64-windows-gnu %s %}
// RUN: %if sysroot-armv7-windows-gnu %{ %kairo --type-check-only --target=armv7-windows-gnu %s %}

import std::env
import std::io
import std::os::*

fn main() -> i32 {
    return 0
}
