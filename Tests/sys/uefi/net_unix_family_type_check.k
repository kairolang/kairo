// Naming the Unix family on a tier whose sockets have none fails the build
// with that tier's reason: wasi:sockets on WASI preview 2, the firmware's TCP
// and UDP protocols on UEFI. The file itself builds on Linux, where the family
// exists.

import sys::error::*
import sys::net

fn main() -> i32 {
    try {
        var s = net::open(net::Family::Unix, net::Kind::Stream)
    } catch {
        return 1
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi, sysroot-wasm32-wasip2
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys %s 2>&1 | %FileCheck --allow-empty --check-prefix=LINUX %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasip2 %s || true; } 2>&1 | %FileCheck --check-prefix=WASI %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-uefi %s || true; } 2>&1 | %FileCheck --check-prefix=UEFI %s
// LINUX-NOT: error
// WASI: net_unix_family_type_check.k:11:{{[0-9]+}}: error [SC396E]: 'Unix' is unavailable: wasi:sockets has no Unix family: its sockets are TCP and UDP over IPv4 and IPv6
// UEFI: net_unix_family_type_check.k:11:{{[0-9]+}}: error [SC396E]: 'Unix' is unavailable: the firmware's TCP and UDP protocols have no Unix family: UEFI sockets are IPv4 and IPv6 only
