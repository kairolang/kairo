// Under the bare flags, with no library root named, rt/check_fail.c is found
// beside the compiler: for an object with an index check, and for a link of
// objects, whose calls no plan shows. rt/panic_sites.c is not compiled, as
// nothing panics without the builtin library. In a link of objects nothing
// says the program handles a crash, so the failures trap and name no crash
// entry.
//
// %kairo_bin runs with no --builtins-dir or --os-dir, so the runtime root
// comes from the layout around the binary (<prefix>/lib), not from lit.

ffi "c" fn rt_checks(n: i32) -> i32

fn pick(i: usize) -> i32 {
    var a: [i32; 4] = [1, 2, 3, 4]
    return a[i]
}

fn main() -> i32 {
    return rt_checks(0) + pick(1)
}

// with no os layer nothing else ends a crash
@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

// OK-DAG: T kairo_rt_array_bytes
// OK-DAG: T kairo_rt_index_fail

// --- lit wiring -----------------------------------------------------------
// REQUIRES: llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d
// DEFINE: %{bare} = %kairo_bin --error-format=basic --target=x86_64-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib -fno-exceptions
// DEFINE: %{image} = --no-crt --no-default-libs
// RUN: %{bare} %s %S/inputs/check_calls.c %{image} -o %t.d/a.elf
// RUN: %nm %t.d/a.elf | %FileCheck %s --check-prefix=OK --implicit-check-not=kairo_rt_sites
// RUN: %{bare} %s -c --cache-dir %t.d/c -o %t.d/main.o
// RUN: ls %t.d/c/kairo/check_fail.o
// RUN: not ls %t.d/c/kairo/panic_sites.o
//
// A link of objects alone.
// RUN: %{bare} %S/inputs/check_calls.c -c -o %t.d/calls.o
// RUN: %{bare} %t.d/calls.o %{image} -o %t.d/objects.elf
// RUN: %nm %t.d/objects.elf | %FileCheck %s --check-prefix=OK --implicit-check-not=kairo_rt_crash --implicit-check-not=kairo_crash_handler
