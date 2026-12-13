// A shared library carries PT_GNU_STACK's p_memsz too: musl's loader raises
// the default thread stack from every library it maps. 8 MiB by default, the
// --stack-size value when given.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-gnu, llvm-objdump
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --target x86_64-linux-gnu --shared -o %t.d/def.so --cache-dir %t.d/c
// RUN: %objdump -p %t.d/def.so | %FileCheck %s --check-prefix=DEF
// DEF: STACK off
// DEF-NEXT: memsz 0x0000000000800000
// RUN: %kairo %s --target x86_64-linux-gnu --shared --stack-size=2M -o %t.d/big.so --cache-dir %t.d/c
// RUN: %objdump -p %t.d/big.so | %FileCheck %s --check-prefix=BIG
// BIG: STACK off
// BIG-NEXT: memsz 0x0000000000200000
