// A user's own kernel UAPI headers (<linux/input.h>, <linux/if.h>) sit beside
// os's libc headers without a redefinition: a struct from each is usable.

import std::env
import os::*

ffi "c++" import "linux/input.h" as inp
ffi "c++" import "linux/if.h" as nif

fn main() -> i32 {
    var ev: inp::input_event
    var ifr: nif::ifreq
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-musl
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %s --target=x86_64-linux-musl -o %t/leak.o -c --cache-dir %t/c
