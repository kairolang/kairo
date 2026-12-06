// An os family module holds nothing: an area is reached by an import of its
// path, not by a qualified name through `os`. os::linux::fcntl is not a
// member of os::linux, though `import os::linux::fcntl::O_RDONLY` names it.

import os

fn main() -> i32 {
    return os::linux::fcntl::O_RDONLY as i32
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-musl
// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl 2>&1 || true; } | %FileCheck %s
// CHECK: deep_path_rejected.k:8:23: error [R025E]: no member named 'fcntl' in module 'linux'
