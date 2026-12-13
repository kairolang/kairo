// A PE link reserves the main thread's stack: 8 MiB by default
// (/stack: for lld-link, --stack= for the MinGW driver), --stack-size
// instead when given.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-windows-gnu
// REQUIRES: sysroot-x86_64-windows-msvc
// RUN: %kairo %s --target=x86_64-pc-windows-msvc --print-ld-args | %FileCheck %s --check-prefix=MSVC
// MSVC: -stack:8388608
// RUN: %kairo %s --target=x86_64-w64-mingw32 --print-ld-args | %FileCheck %s --check-prefix=GNU
// GNU: --stack=8388608
// RUN: %kairo %s --target=x86_64-pc-windows-msvc --print-ld-args --stack-size=2M | %FileCheck %s --check-prefix=MSVC2
// MSVC2: -stack:2097152
// RUN: %kairo %s --target=x86_64-w64-mingw32 --print-ld-args --stack-size=512K | %FileCheck %s --check-prefix=GNU2
// GNU2: --stack=524288
