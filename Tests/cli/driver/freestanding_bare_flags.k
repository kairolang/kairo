// The bare build is the explicit set --no-builtins --no-oslib --no-syslib
// --no-stdlib --no-crt --no-default-libs, beside --freestanding or not:
// no prelude (a builtin name is unknown), no std, no C startup, no default
// libraries and no runtime. --no-builtins may keep os, which is written
// without the builtin library: the os layer's start code is then the entry
// and its runtime joins the link only for what the program uses.

fn main() -> i32 {
    var s: string = "hi"
    return 0
}

// PRELUDE: error [R021E]: unknown type name 'string'

// STD: error [R011E]

// LD: -e main
// LD-NOT: /kairo/{{[a-z0-9_]+}}.o

// LINUX-NOT: crt1.o
// LINUX-NOT: -lc
// LINUX: -e main

// OSKEPT: -e os_free_start
// OSKEPT-SAME: /kairo/free_start.o

// CHAIN: error [U031E]: --no-builtins needs --no-syslib --no-stdlib

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t && mkdir -p %t
// RUN: { %kairo %s --type-check-only --target=x86_64-unknown-none-elf --freestanding --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs 2>&1 || true; } | %FileCheck %s --check-prefix=PRELUDE
// RUN: echo 'import std::ctypes' > %t/imp.k
// RUN: echo 'fn main() -> i32 { return 0 }' >> %t/imp.k
// RUN: { %kairo %t/imp.k --type-check-only --target=x86_64-unknown-none-elf --freestanding --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs 2>&1 || true; } | %FileCheck %s --check-prefix=STD
// RUN: echo 'fn main() -> i32 { return 0 }' > %t/m.k
// RUN: echo '@handler(crash) fn on_crash(msg: *const u8, len: usize, code: i32) -> ! { while true { } }' >> %t/m.k
// RUN: %kairo %t/m.k --target=x86_64-unknown-none-elf --freestanding --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --print-ld-args -o %t/m.x64 | %FileCheck %s --check-prefix=LD
// RUN: %if sysroot-x86_64-linux-musl %{ %kairo %t/m.k --target=x86_64-linux-musl --freestanding --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --print-ld-args -o %t/m.lx | %FileCheck %s --check-prefix=LINUX %}
// RUN: %kairo %t/m.k --target=x86_64-unknown-none-elf --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --print-ld-args -o %t/m2.x64 | %FileCheck %s --check-prefix=OSKEPT
// RUN: { %kairo %t/m.k --type-check-only --target=x86_64-unknown-none-elf --no-builtins 2>&1 || true; } | %FileCheck %s --check-prefix=CHAIN
