// A file inside an os module directory cannot be named from outside the
// module: os::linux::consts is not a member of os::linux, though its names
// are os::linux::NAME.

import os

fn main() -> i32 {
    return os::linux::consts::O_RDONLY as i32
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-musl
// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl 2>&1 || true; } | %FileCheck %s
// CHECK: deep_path_rejected.k:8:23: error [R025E]: no member named 'consts' in module 'linux'
