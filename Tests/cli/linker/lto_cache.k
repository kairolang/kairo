// The modules a link compiles from bitcode are kept for the links after it, on
// ELF and on Mach-O: one entry, found again by the same link. An input that
// changed makes a second, and a linker of another LLVM revision a third, so
// neither is given what the first one compiled. --no-cache keeps nothing
// REQUIRES: kld, kcc
// UNSUPPORTED: host-windows

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %if sysroot-x86_64-linux-musl %{ rm -rf %t.elf && python3 %S/inputs/lto_cache.py %kairo_bin %s x86_64-linux-musl %t.elf | %FileCheck %s %}
// RUN: %if sysroot-arm64-macosx %{ rm -rf %t.macho && python3 %S/inputs/lto_cache.py %kairo_bin %s arm64-apple-macosx14.0 %t.macho | %FileCheck %s %}
// CHECK: words without a cache: []
// CHECK-NEXT: capped: True
// CHECK-NEXT: first link: 1
// CHECK-NEXT: same again: 1
// CHECK-NEXT: changed input: 2
// CHECK-NEXT: other revision: 3
