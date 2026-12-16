// Two link units with a runtime array each: a Kairo shared library
// (inputs/runtime_stack_rt_lib.k) and the program linked against it. Each
// unit links rt/stack_limit.c into itself and so has its own slot and cold
// path; the program's arrays still take the stack through the OS layer's
// hook, and the library's hold their elements on the stack path and above
// the cap on the heap path.

import std::io

ffi "c" fn rta_lib_sum(n: usize) -> u64

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

fn own(n: usize) {
    var here: u8      = 7
    var a:    [u8; n]
    a[n - 1] = here
    var pa = unsafe (&a[0] as unsafe *u8) as usize
    var ph = unsafe (&here as unsafe *u8) as usize
    var d  = if (pa > ph) => (pa - ph) else => ph - pa
    io::println(f"own: stack {d < (1 << 20)} {a[n - 1]}")
}

fn main() -> i32 {
    own(len_of(64))
    io::println(
        f"lib: {rta_lib_sum(len_of(100))} {rta_lib_sum(len_of(1 << 20))}",
    )

    own(len_of(64))
    return 0
}

// CHECK: own: stack true 7
// CHECK-NEXT: lib: 295 3145722
// CHECK-NEXT: own: stack true 7

// LIB-DAG: T __kairo_stack_slow
// LIB-DAG: {{[DdBb]}} __kairo_stack_low

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-linux-gnu, run-x86_64-linux-gnu, llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %S/inputs/runtime_stack_rt_lib.k --target=x86_64-linux-gnu --shared -o %t.d/librtalib.so --cache-dir %t.d/c1
// RUN: %kairo %s --target=x86_64-linux-gnu -L %t.d -l rtalib -o %t.d/app --cache-dir %t.d/c2
// RUN: env LD_LIBRARY_PATH=%t.d %t.d/app | %FileCheck %s
// RUN: %nm %t.d/librtalib.so | %FileCheck %s --check-prefix=LIB --implicit-check-not=_Z18__kairo_stack_slow
