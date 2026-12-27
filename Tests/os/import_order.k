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
// os type-checks with std::io and std::env imported before it, on every
// target with a sysroot. Their headers reach some of the libc types os
// names (musl declares them all in one shared header), and the copy reached
// first is outside os's header, so os names those types through its
// own shim
//

import std::env
import std::io
import os::*

fn main() -> i32 {
    return 0
}
