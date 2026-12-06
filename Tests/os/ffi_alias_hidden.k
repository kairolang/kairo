// The ffi alias of an os file is private to that file: an importer
// reaches the Kairo declarations os re-exports and nothing of the C
// headers behind them, through a module path or through an import alias.

import os
import os::*
fn main() -> i32 {
    var t: linux::c::timespec
    return os::linux::c::kos::err()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-musl
// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl 2>&1 || true; } | %FileCheck %s
// CHECK: ffi_alias_hidden.k:8:19: error [R025E]: no type named 'c' in 'linux'
// CHECK: ffi_alias_hidden.k:9:23: error [R025E]: no member named 'c' in module 'linux'
