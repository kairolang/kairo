// rt/stack_limit.c defines a runtime array's stack limit once per link: the
// slot, the hook's weak default, __kairo_stack_set and the fit check's cold
// path. A hosted program with a runtime array links one definition of each,
// and the OS layer's hook still answers. __kairo_stack_set is callable: a
// limit no stack reaches sends every later runtime array of the thread to the
// heap (runtime_stack_rt_set.c). A program with no runtime array links none
// of it, unless its C calls __kairo_stack_set: that links too, the cold
// path's weak reference to the overflow check left null and never called.

import std::io

ffi "c" fn kairo_test_no_stack()

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

fn report(who: string, n: usize) {
    var here: u8      = 7
    var a:    [u8; n]
    a[n - 1] = here
    var pa = unsafe (&a[0] as unsafe *u8) as usize
    var ph = unsafe (&here as unsafe *u8) as usize
    var d  = if (pa > ph) => (pa - ph) else => ph - pa
    io::println(f"{who}: stack {d < (1 << 20)} {a[n - 1]}")
}

fn main() -> i32 {
    report("hook", len_of(64))
    kairo_test_no_stack()
    report("set", len_of(64))
    return 0
}

// CHECK: hook: stack true 7
// CHECK: set: stack false 7

// LINK-DAG: {{[DdBb]}} __kairo_stack_low
// LINK-DAG: T __kairo_stack_set
// LINK-DAG: T __kairo_stack_slow

// NONE: main

// SET-DAG: w __kairo_rta_bytes
// SET-DAG: T __kairo_stack_set

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux, llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s %S/runtime_stack_rt_set.c -o %t.d/a.exe
// RUN: %t.d/a.exe | %FileCheck %s
// RUN: %nm %t.d/a.exe | %FileCheck %s --check-prefix=LINK --implicit-check-not=_Z18__kairo_stack_slow
// RUN: printf 'fn main() -> i32 {\n    return 0\n}\n' > %t.d/plain.k
// RUN: %kairo %t.d/plain.k -o %t.d/plain.exe
// RUN: %nm %t.d/plain.exe | %FileCheck %s --check-prefix=NONE --implicit-check-not=__kairo_stack_slow --implicit-check-not=__kairo_stack_low --implicit-check-not=__kairo_stack_set
// RUN: %kairo %t.d/plain.k %S/runtime_stack_rt_set.c -o %t.d/set.exe
// RUN: %t.d/set.exe
// RUN: %nm %t.d/set.exe | %FileCheck %s --check-prefix=SET
