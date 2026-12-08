// A module the TIERS file marks lost on a tier fails the build there with the reason,
// never at run time. The fixture's fs module is lost on WASI.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-wasm32-wasi
// RUN: { %kairo --type-check-only --os-dir %S/gen/os --target wasm32-wasi %S/gen/use.k || true; } 2>&1 | %FileCheck %s
// CHECK: fs.k:{{[0-9]+}}:5: error [R010E]: "fs does not exist on wasi: the fixture gives it no file system"
