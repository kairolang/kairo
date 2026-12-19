// The x86 targets with no OS set their own defaults from the triple:
//   i686-unknown-none-elf     32-bit protected mode
//   x86_64-unknown-none-elf   64-bit long mode
//   i686-unknown-none-code16  16-bit real mode, 32-bit registers
// The link takes no C runtime startup object and no C library, is static,
// and enters at main; code is compiled for a fixed address, and on 32-bit
// for a CPU without SSE. The builtin library and the prelude stay on: a
// string literal still finds its type (no SC032E), where --freestanding,
// which turns the prelude off, reports it. The link defaults are read off
// links of objects, which compile nothing. A program that gives up the
// prelude with --freestanding compiles and links for all three.

fn main() -> i32 {
    return 0
}

// a bare no-OS build has no runtime to supply the crash path (SC392E)
@handler(crash)
@no_warn(SC391W)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

// I686: -triple i686-unknown-none-elf
// I686-SAME: -target-cpu i686
// I686-SAME: -mrelocation-model static
// CODE16: -triple i686-unknown-none-code16
// CODE16-SAME: -target-cpu i686
// X64: -triple x86_64-unknown-none-elf
// X64-SAME: -mrelocation-model static
// X64-NOT: -target-cpu i686
// LD: -static
// LD-NOT: crt1.o
// LD-NOT: -lc
// LD: -e main
// PRELUDE-NOT: SC032E
// NOPRELUDE: error [SC032E]: this expression needs the 'string' lang item

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.i686 %t.x64 %t.c16
// RUN: %kairo %s --target=i686-unknown-none-elf --print-clang-args | %FileCheck %s --check-prefix=I686
// RUN: %kairo %s --target=i686-unknown-none-code16 --print-clang-args | %FileCheck %s --check-prefix=CODE16
// RUN: %kairo %s --target=x86_64-unknown-none-elf --print-clang-args | %FileCheck %s --check-prefix=X64
// RUN: %kairo %s --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions -c -o %t.i686.o
// RUN: %kairo %s --target=x86_64-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions -c -o %t.x64.o
// RUN: %kairo %s --target=i686-unknown-none-code16 --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions -c -o %t.c16.o
// RUN: %kairo %t.i686.o --target=i686-unknown-none-elf --print-ld-args -o %t.i686 2>/dev/null | %FileCheck %s --check-prefix=LD
// RUN: %kairo %t.x64.o --target=x86_64-unknown-none-elf --print-ld-args -o %t.x64 2>/dev/null | %FileCheck %s --check-prefix=LD
// RUN: %kairo %t.c16.o --target=i686-unknown-none-code16 --print-ld-args -o %t.c16 2>/dev/null | %FileCheck %s --check-prefix=LD
// RUN: { %kairo %S/inputs/string_literal.k --target=i686-unknown-none-elf --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=PRELUDE --allow-empty
// RUN: { %kairo %S/inputs/string_literal.k --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=NOPRELUDE
// RUN: %kairo %s --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions -o %t.i686 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: %kairo %s --target=x86_64-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions -o %t.x64 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: %kairo %s --target=i686-unknown-none-code16 --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions -o %t.c16 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: od -An -tx1 -N5 %t.i686 | %FileCheck %s --check-prefix=ELF32
// RUN: od -An -tx1 -N5 %t.x64 | %FileCheck %s --check-prefix=ELF64
// RUN: od -An -tx1 -N5 %t.c16 | %FileCheck %s --check-prefix=ELF32
// QUIET-NOT: {{warning|error}}
// ELF32: 7f 45 4c 46 01
// ELF64: 7f 45 4c 46 02
