// An f80 on x86_64 MSVC: x87 exists but the ABI's `long double` is binary64,
// so the spelling is TypeResolve's P003E and nothing from the builtin
// library's f80 formatting (FmtBuf::put_f80, declared only where `long
// double` is x87 extended) leaks out. Needs the MSVC sysroot: without one the
// compile stops at P008E before any type is resolved.

import std::io

fn main() -> i32 {
    var x: f80 = -1.25
    io::println(f"{x}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-windows-msvc
// RUN: { %kairo %s --target=x86_64-pc-windows-msvc --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK:     fmt_f80_guard_msvc.k:10:{{[0-9]+}}: error [P003E]: 'f80' is unavailable on 'x86_64-pc-windows-msvc': x87 exists but this ABI's 'long double' is binary64
// CHECK-NOT: fmt_buf
// CHECK-NOT: put_f80
