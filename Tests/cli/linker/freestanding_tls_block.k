// A --freestanding image on ELF whose start code sets the thread register
// (free_start.c) gets the main thread's thread-local block from the link:
// __kairo_tls_block to __kairo_tls_block_end, aligned to A = max(the
// template's alignment, 16), round_up(memsz, A) + 2 * A + 32 bytes, beside
// the template's bounds. An image script holds it in its .bss; a link with no
// --image takes it from a script inserted after .bss. The raw binaries (flat)
// are checked to link.

thread counter: u32 = 41
thread zeroed: u64 = 0

fn main() -> i32 {
    counter += 1
    zeroed += counter as u64
    return counter as i32
}

// CHECK: tls block: size-ok aligned
// LINK-NOT: error

// --- lit wiring -----------------------------------------------------------
// REQUIRES: llvm-nm
// RUN: rm -f %t.x64 %t.mb32 %t.mb64 %t.a64 %t.rv64 %t.flat %t.c16
// RUN: %kairo %s --target=x86_64-unknown-none-elf --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -o %t.x64
// RUN: %nm %t.x64 | python3 %S/inputs/tls_block_check.py | %FileCheck %s
// RUN: %kairo %s --target=i686-unknown-none-elf --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 -o %t.mb32
// RUN: %nm %t.mb32 | python3 %S/inputs/tls_block_check.py | %FileCheck %s
// RUN: %kairo %s --target=x86_64-unknown-none-elf --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 -o %t.mb64
// RUN: %nm %t.mb64 | python3 %S/inputs/tls_block_check.py | %FileCheck %s
// RUN: %kairo %s --target=aarch64-unknown-none-elf --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --image=virt -o %t.a64
// RUN: %nm %t.a64 | python3 %S/inputs/tls_block_check.py | %FileCheck %s
// RUN: %kairo %s --target=riscv64-unknown-none-elf --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --image=virt -o %t.rv64
// RUN: %nm %t.rv64 | python3 %S/inputs/tls_block_check.py | %FileCheck %s
// RUN: %kairo %s --target=x86_64-unknown-none-elf --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --image=flat -o %t.flat 2>&1 | %FileCheck %s --check-prefix=LINK --allow-empty
// RUN: test -s %t.flat
// RUN: %kairo %s --target=i686-unknown-none-code16 --freestanding --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --image=flat -o %t.c16 2>&1 | %FileCheck %s --check-prefix=LINK --allow-empty
// RUN: test -s %t.c16
