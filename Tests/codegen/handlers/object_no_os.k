// A target with no operating system needs the handler (SC392E). One in a linked
// object is the program's.

fn main() -> i32 {
    var x = 0
    assert x == 0
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf '@handler(crash)\nfn on_crash(msg: *const u8, len: usize, code: i32) -> ! {\n    while true {}\n}\n' > %t.d/h.k
// RUN: { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target thumbv6m-none-eabi %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: [SC392E]
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target thumbv6m-none-eabi -c %t.d/h.k -o %t.d/h.o
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target thumbv6m-none-eabi %s %t.d/h.o --type-check-only 2>&1 | %FileCheck %s --check-prefix=OK --implicit-check-not=SC392 --allow-empty
// OK-NOT: SC392
