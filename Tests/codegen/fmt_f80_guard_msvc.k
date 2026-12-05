// An f80 hole on the MSVC target: x87 exists but this ABI's `long double` is
// binary64, so FmtBuf::put_f80 is not declared and the error is TypeResolve's
// P003E at the spelling. Needs the MSVC sysroot to name the target; the host
// and aarch64 checks live in fmt_f80_guard.k.

import std::io

fn main() -> i32 {
    var x: f80 = -1.25
    var y: f80 = 0.0
    io::println(f"{x} {y} {x:.3}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, sysroot-x86_64-windows-msvc
// RUN: { %kairo %s --target=x86_64-pc-windows-msvc --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=MSVC
// MSVC:     fmt_f80_guard_msvc.k:{{[0-9]+}}:{{[0-9]+}}: error [P003E]: 'f80' is unavailable on 'x86_64-pc-windows-msvc': x87 exists but this ABI's 'long double' is binary64
// MSVC-NOT: fmt_buf
// MSVC-NOT: put_f80
