// rt/check_fail.c and rt/panic_sites.c are compiled for a target with no C
// library as they are for a hosted one, and each joins a link for the symbols
// an object names: an image on a machine with no OS and a UEFI program define
// the functions its C objects call.

ffi "c" fn rt_checks(n: i32) -> i32
ffi "c" fn rt_sites(n: i32) -> i32

fn main() -> i32 {
    return rt_checks(0) + rt_sites(0)
}

// ALL-DAG: T kairo_rt_array_bytes
// ALL-DAG: T kairo_rt_array_fail
// ALL-DAG: T kairo_rt_assert_fail
// ALL-DAG: T kairo_rt_index_fail
// ALL-DAG: {{[TW]}} kairo_rt_sites_find
// ALL-DAG: {{[TW]}} kairo_rt_sites_register
// ALL-DAG: {{[TW]}} kairo_rt_sites_text
// ALL-DAG: {{[TW]}} kairo_rt_sites_unregister

// --- lit wiring -----------------------------------------------------------
// REQUIRES: llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s %S/inputs/check_calls.c %S/inputs/sites_calls.c --target=x86_64-unknown-none-elf -o %t.d/none.elf
// RUN: %nm %t.d/none.elf | %FileCheck %s --check-prefix=ALL
// RUN: %if sysroot-aarch64-uefi %{ %kairo %s %S/inputs/check_calls.c %S/inputs/sites_calls.c --target=aarch64-unknown-uefi -o %t.d/uefi.efi %}
//
// A compile alone leaves the objects in the cache directory for a link made
// by hand.
// RUN: %kairo %s -c --target=x86_64-unknown-none-elf --cache-dir %t.d/c -o %t.d/main.o
// RUN: ls %t.d/c/kairo/check_fail.o %t.d/c/kairo/panic_sites.o %t.d/c/kairo/stack_limit.o
