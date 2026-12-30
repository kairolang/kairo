// Under the bare flags a second build that takes its object from the
// incremental cache links the runtime files the object calls, as the first
// does: rt/stack_limit.c and rt/check_fail.c for a runtime array, the second
// alone for an index check.

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

fn main() -> i32 {
    eval if defined!(ARRAY) {
        var a: [u8; len_of(16)]
        a[3] = 3
        return a[3]
    } else {
        var a: [i32; 4] = [1, 2, 3, 4]
        return a[len_of(1)]
    }
}

// HIT: incremental: hit

// with no os layer nothing else ends a crash
@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

// ARRAY-DAG: T __kairo_stack_slow
// ARRAY-DAG: T kairo_rt_array_bytes
// INDEX: T kairo_rt_index_fail

// --- lit wiring -----------------------------------------------------------
// REQUIRES: llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d
// DEFINE: %{build} = env KAIRO_NO_CACHE=0 %kairo %s %S/../arrays/runtime_stack_rt_alloc.c --target=x86_64-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --incremental-sema --print-incr-status
// RUN: %{build} -DARRAY --cache-dir %t.d/a -o %t.d/a.elf
// RUN: %{build} -DARRAY --cache-dir %t.d/a -o %t.d/a.elf 2>&1 | %FileCheck %s --check-prefix=HIT
// RUN: %nm %t.d/a.elf | %FileCheck %s --check-prefix=ARRAY
// RUN: %{build} --cache-dir %t.d/i -o %t.d/i.elf
// RUN: %{build} --cache-dir %t.d/i -o %t.d/i.elf 2>&1 | %FileCheck %s --check-prefix=HIT
// RUN: %nm %t.d/i.elf | %FileCheck %s --check-prefix=INDEX --implicit-check-not=__kairo_stack
