// The ffi alias of a std::os file is private to that file: an importer
// reaches the Kairo declarations std::os re-exports and nothing of the C
// headers behind them, through a module path or through an import alias.

import std::os
import std::os::linux::sys as k

fn main() -> i32 {
    var t: k::c::timespec
    return os::linux::sys::c::kos::err()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-musl
// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl 2>&1 || true; } | %FileCheck %s
// CHECK: ffi_alias_hidden.k:9:15: error [R025E]: no type named 'c' in 'k'
// CHECK: ffi_alias_hidden.k:10:28: error [R025E]: no member named 'c' in module 'sys'
