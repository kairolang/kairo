// --lto takes off, thin or full and rejects anything else. On an ELF target
// with an OS the Kairo TUs are then compiled for that LTO.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --print-clang-args --target=x86_64-linux-musl --lto=thin || true; } | %FileCheck %s --check-prefix=OKN
// OKN: -flto=thin
// RUN: { %kairo %s --print-clang-args --target=x86_64-linux-musl --lto=bogus 2>&1 || true; } | %FileCheck %s --check-prefix=BAD
// BAD: error [U003E]: invalid value 'bogus' for flag '--lto'; accepted: off, thin, full
