// sys::net is a compile error with the reason on every tier without
// sockets, never a run-time failure: a real build for WASI stops at the
// module's reason, and the generated module carries the reason for UEFI,
// legacy BIOS and bare freestanding, where no compiler gets as far as sys
// today.

import sys::net

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasi
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasi %s || true; } 2>&1 | %FileCheck --check-prefix=WASI %s
// RUN: %FileCheck --check-prefix=GEN %s < %t.sys/net.k
// WASI: net.k:{{[0-9]+}}:5: error [R010E]: "net does not exist on wasi: its WASI backend (wasi:sockets of preview 2) is not written yet; the shipped wasi-libc is preview 1, which cannot make a socket"
// GEN-DAG: compile_error!("net does not exist on uefi: its firmware backend (the TCP4, TCP6, UDP4, UDP6 and DNS4 protocols) is not written yet")
// GEN-DAG: compile_error!("net does not exist on legacy: the BIOS has no network stack outside PXE's UNDI driver, which sys does not drive")
// GEN-DAG: compile_error!("net does not exist on freestanding: a bare machine has no network device sys knows")
