// The linked executable's PT_GNU_STACK segment carries the stack size in
// p_memsz: 8 MiB by default, the --stack-size value when given.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-musl, host-x86_64, host-linux, llvm-objdump
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --target x86_64-linux-musl -o %t.d/def --cache-dir %t.d/c
// RUN: %objdump -p %t.d/def | %FileCheck %s --check-prefix=DEF
// DEF: STACK off
// DEF-NEXT: memsz 0x0000000000800000
// RUN: %kairo %s --target x86_64-linux-musl --stack-size=2M -o %t.d/big --cache-dir %t.d/c
// RUN: %objdump -p %t.d/big | %FileCheck %s --check-prefix=BIG
// BIG: STACK off
// BIG-NEXT: memsz 0x0000000000200000
