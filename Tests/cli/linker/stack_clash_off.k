// A translation unit that declares a runtime array is compiled with
// stack-clash probing on Linux and the BSDs, so a stack limit reported
// wrong faults at the guard page. -fno-stack-clash-protection turns it
// off; -fstack-clash-protection turns it on for every translation unit.

fn fill(n: usize) -> usize {
    var a: [u8; n]
    return a.size()
}

fn main() -> i32 {
    return fill(4) as i32 - 4
}

// --- lit wiring ---
// RUN: rm -rf %t.dir && mkdir -p %t.dir
// RUN: cd %t.dir && %kairo %s --target=x86_64-linux-musl --emit=llvm-ir -o %t.dir/on.ll
// RUN: %FileCheck %s --check-prefix=ON --input-file=%t.dir/on.ll
// ON: "probe-stack"="inline-asm"
// RUN: cd %t.dir && %kairo %s --target=x86_64-linux-musl -fno-stack-clash-protection --emit=llvm-ir -o %t.dir/off.ll
// RUN: %FileCheck %s --check-prefix=OFF --input-file=%t.dir/off.ll
// OFF-NOT: probe-stack
// RUN: { %kairo %s --print-clang-args --target=x86_64-linux-musl -fstack-clash-protection || true; } | %FileCheck %s --check-prefix=ALL
// ALL: -fstack-clash-protection
// RUN: { %kairo %s --print-clang-args --target=x86_64-linux-musl || true; } | %FileCheck %s --check-prefix=DEFAULT
// DEFAULT-NOT: -fstack-clash-protection
