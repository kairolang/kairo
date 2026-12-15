// A runtime array's storage is aligned to max(alignof T, 16) on both paths:
// an @align(64) element on the stack (the program's hook reports a limit)
// and on the heap (above the cap); with a hook that knows no limit (the
// program's own, runtime_stack_none.c) every array takes the heap.

import std::io

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

struct Wide {
    @align(64) var v: u64 = 0
}

fn probe(n: usize) {
    var here: u64 = 0
    var a: [Wide; n]
    var pa = unsafe (&a[0] as unsafe *Wide) as usize
    var ph = unsafe (&here as unsafe *u64) as usize
    var d = if (pa > ph) => (pa - ph) else => ph - pa
    io::println(f"{n} stack {d < (1 << 20)} aligned {pa % 64 == 0}")
}

fn main() -> i32 {
    probe(len_of(4))
    probe(len_of(100000))
    return 0
}

// --- lit wiring ---
// REQUIRES: host-linux
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/runtime_stack_hook.c -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=HOOK --match-full-lines
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/runtime_stack_none.c -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=NONE --match-full-lines
// HOOK:      4 stack true aligned true
// HOOK-NEXT: 100000 stack false aligned true
// NONE:      4 stack false aligned true
// NONE-NEXT: 100000 stack false aligned true
