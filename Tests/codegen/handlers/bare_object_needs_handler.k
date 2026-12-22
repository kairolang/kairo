// Linking an object does not give a target with no operating system a crash
// handler: without one in the program or the object, SC392E stays. It goes when
// an object beside that one has the handler.

fn main() -> i32 {
    var x = 0
    assert x == 0
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: echo 'fn helper() {}' > %t.d/u.k
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target thumbv6m-none-eabi -c %t.d/u.k -o %t.d/u.o
// RUN: { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target thumbv6m-none-eabi %s %t.d/u.o --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: error [SC392E]
// RUN: printf '@handler(crash)\nfn on_crash(msg: *const u8, len: usize, code: i32) -> ! {\n    while true {}\n}\n' > %t.d/h.k
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target thumbv6m-none-eabi -c %t.d/h.k -o %t.d/h.o
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target thumbv6m-none-eabi %s %t.d/u.o %t.d/h.o --type-check-only 2>&1 | %FileCheck %s --check-prefix=OK --implicit-check-not=SC392 --allow-empty
// OK-NOT: SC392
