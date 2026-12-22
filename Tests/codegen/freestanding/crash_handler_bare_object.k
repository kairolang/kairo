// A link of objects under the bare flags on a machine with no OS has no runtime
// to end a crash. rt/stack_limit.c joins such a link and supplies no crash
// entry, so the program must define a `@handler(crash)` as it must without the
// object, and is told so before the link.

fn pick(i: usize) -> i32 {
    var a: [i32; 4] = [1, 2, 3, 4]
    return a[i]
}

fn main() -> i32 {
    return pick(1)
}

// CHECK: error [SC392E]: a program on this target must define a function marked '@handler(crash)'

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf 'int other(void) { return 0; }\n' > %t.d/other.c
// RUN: %kairo %t.d/other.c --target=x86_64-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib -fno-exceptions -c -o %t.d/other.o
// RUN: { %kairo %s %t.d/other.o --target=x86_64-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions -o %t.d/a.elf 2>&1 || true; } | %FileCheck %s --implicit-check-not=kairo_rt_crash
