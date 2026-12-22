// `==` on two nullable pointers is the pointers' compare: null is a pattern of
// the pointer, so no null test stands beside it. The function is behind
// @no_inline so its code can be read on its own.

@no_inline
fn k_eq(a: *i32?, b: *i32?) -> bool = a == b

fn main() -> i32 {
    var x: i32 = 1
    var y: i32 = 1
    var n: *i32? = null
    var p: *i32? = &x
    var q: *i32? = &y
    if !k_eq(n, n) || !k_eq(p, p) || k_eq(p, q) || k_eq(p, n) || k_eq(n, q) {
        return 1
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// Instruction pins, x86_64-linux-musl -O2.
// REQUIRES: clang, llvm-objdump, sysroot-x86_64-linux-musl, run-x86_64-linux-musl
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s --target=x86_64-linux-musl -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: %objdump -d --no-show-raw-insn %t.exe > %t.asm
// RUN: %FileCheck %s --check-prefix=PIN < %t.asm
// PIN-LABEL: 4k_eq{{.*}}>:
// PIN-NEXT: cmpq %rsi, %rdi
// PIN-NEXT: sete %al
// PIN-NEXT: retq
