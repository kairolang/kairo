// A program built with the bare flags and no root flag finds the runtime
// beside the compiler, as a source tree's build finds it with its roots: an
// object with a runtime array names the stack limit's slot and cold path, and
// rt/stack_limit.c defines them. With the program's own allocator the link
// succeeds; without it the link names the allocator and nothing else. A bare
// program with no runtime array takes no stack limit object.
//
// %kairo_bin runs with no --builtins-dir or --os-dir, so the runtime root
// comes from the layout around the binary (<prefix>/lib), not from lit.

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

fn work(n: usize) -> i32 {
    var a: [u8; n]
    a[n - 1] = 3
    return a[n - 1] as i32 + a[0] as i32
}

fn main() -> i32 {
    return work(len_of(16))
}

// with no os layer nothing else ends a crash
@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

// OK-DAG: T kairo_global_alloc
// OK-DAG: {{[BDT]}} __kairo_stack_low
// OK-DAG: T __kairo_stack_slow

// LINK-DAG: error [L002E]: undefined symbol: kairo_global_alloc
// LINK-DAG: error [L002E]: undefined symbol: kairo_global_free
// LINK-DAG: error [L002E]: undefined symbol: memset

// PLAIN: T main

// --- lit wiring -----------------------------------------------------------
// REQUIRES: llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d
//
// With the allocator: links, and the runtime defines the slot and cold path.
// RUN: %kairo_bin %s %S/../arrays/runtime_stack_rt_alloc.c --target=x86_64-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions -o %t.d/ok64.elf
// RUN: %nm %t.d/ok64.elf | %FileCheck %s --check-prefix=OK
// RUN: %kairo_bin %s %S/../arrays/runtime_stack_rt_alloc.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions -o %t.d/ok32.elf
// RUN: %nm %t.d/ok32.elf | %FileCheck %s --check-prefix=OK
//
// Without it: the link names the allocator, not the stack limit.
// RUN: { %kairo_bin --error-format=basic %s --target=x86_64-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions -o %t.d/a64.elf 2>&1 || true; } | %FileCheck %s --check-prefix=LINK --implicit-check-not=__kairo_stack_low --implicit-check-not=__kairo_stack_slow
// RUN: { %kairo_bin --error-format=basic %s --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions -o %t.d/a32.elf 2>&1 || true; } | %FileCheck %s --check-prefix=LINK --implicit-check-not=__kairo_stack_low --implicit-check-not=__kairo_stack_slow
//
// No runtime array: no stack limit object joins the link.
// RUN: printf '@handler(crash)\nfn on_crash(msg: *const u8, len: usize, code: i32) -> ! {\n    while true { }\n}\n\nfn main() -> i32 { return 0 }\n' > %t.d/plain.k
// RUN: %kairo_bin %t.d/plain.k --target=x86_64-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions -o %t.d/plain64.elf
// RUN: %nm %t.d/plain64.elf | %FileCheck %s --check-prefix=PLAIN --implicit-check-not=__kairo_stack
// RUN: %kairo_bin %t.d/plain.k --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions -o %t.d/plain32.elf
// RUN: %nm %t.d/plain32.elf | %FileCheck %s --check-prefix=PLAIN --implicit-check-not=__kairo_stack
