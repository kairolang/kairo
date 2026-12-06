// The user's 32-bit struct stat and os's 64-bit one are two types: passing one
// to the other is a compile error, not a silent layout mismatch.

// REQUIRES: sysroot-i686-linux-gnu
ffi "c++" import "user_stat.hh" as u

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::libc as posix_libc
}

fn main() -> i32 {
    var st: u::user_stat
    return unsafe posix_libc::fstat(0, unsafe &st)
}

// MIX: error [SC063E]: no matching overload for call to 'fstat'

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only --target=i686-linux-gnu -I %S %s || true; } 2>&1 | %FileCheck %s --check-prefix=MIX
