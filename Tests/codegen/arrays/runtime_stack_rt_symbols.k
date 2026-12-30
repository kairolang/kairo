// A program object that uses a runtime array defines none of the stack
// limit's entities: it declares the slot and the fit check's cold path, which
// rt/stack_limit.c defines once per link, and the index failure, which
// rt/check_fail.c defines. The overflow check is the cold path's own call
// (rt_checks/stack_limit_array_bytes.k). The same hosted, on a machine with
// no OS, under --freestanding, on UEFI and under the bare flags.

@no_inline
fn sink(p: *u8) { }

fn work(n: usize) -> u8 {
    var a: [u8; n]
    sink(&a[0])
    return a[0]
}

fn main() -> i32 {
    return work(4)
}

// OBJ-DAG: U {{_?}}kairo_rt_index_fail
// OBJ-DAG: U {{_?}}__kairo_stack_low
// OBJ-DAG: U {{_?}}__kairo_stack_slow

// --- lit wiring -----------------------------------------------------------
// REQUIRES: llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -c -o %t.d/host.o
// RUN: %nm %t.d/host.o | %FileCheck %s --check-prefix=OBJ --implicit-check-not=__kairo_stack_query --implicit-check-not=__kairo_stack_floor --implicit-check-not=__kairo_stack_set --implicit-check-not=_Z18__kairo_stack_slow
// RUN: %kairo %s --target=x86_64-unknown-none-elf -c -o %t.d/metal.o
// RUN: %nm %t.d/metal.o | %FileCheck %s --check-prefix=OBJ --implicit-check-not=__kairo_stack_query --implicit-check-not=__kairo_stack_floor --implicit-check-not=__kairo_stack_set --implicit-check-not=_Z18__kairo_stack_slow
// RUN: %kairo %s --target=x86_64-unknown-none-elf --freestanding -c -o %t.d/free.o
// RUN: %nm %t.d/free.o | %FileCheck %s --check-prefix=OBJ --implicit-check-not=__kairo_stack_query --implicit-check-not=__kairo_stack_floor --implicit-check-not=__kairo_stack_set --implicit-check-not=_Z18__kairo_stack_slow
// RUN: %kairo %s --no-builtins --no-oslib --no-syslib --no-stdlib -c -o %t.d/bare.o
// RUN: %nm %t.d/bare.o | %FileCheck %s --check-prefix=OBJ --implicit-check-not=__kairo_stack_query --implicit-check-not=__kairo_stack_floor --implicit-check-not=__kairo_stack_set --implicit-check-not=_Z18__kairo_stack_slow
// RUN: %if sysroot-x86_64-uefi %{ %kairo %s --target=x86_64-unknown-uefi -c -o %t.d/uefi.o %}
// RUN: %if sysroot-x86_64-uefi %{ %nm %t.d/uefi.o | %FileCheck %s --check-prefix=OBJ --implicit-check-not=__kairo_stack_query --implicit-check-not=__kairo_stack_floor --implicit-check-not=__kairo_stack_set --implicit-check-not=_Z18__kairo_stack_slow %}
