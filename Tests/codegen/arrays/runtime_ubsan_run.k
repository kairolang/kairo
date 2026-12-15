// A runtime array's stack storage is a byte VLA of length 0 on the heap
// path and for an empty array, which -fsanitize=vla-bound traps. A function
// that declares one is out of that check's reach, so the program runs the
// same with the sanitizer on: empty, heap path (a hook that knows no limit),
// and stack path (one that reports a limit).

import std::io

@no_inline
fn total(n: usize) -> usize {
    var a: [u8; n]
    var t: usize = 0
    for var i: usize = 0; i < a.size(); ++i {
        a[i] = 1
        t += a[i] as usize
    }

    return t
}

fn main() -> i32 {
    io::println(f"{total(0)} {total(5)} {total(1 << 20)}")
    return 0
}

// --- lit wiring ---
// REQUIRES: host-linux
// RUN: { %kairo %s --cxx-flags=-fsanitize=vla-bound --cxx-flags=-fsanitize-trap=vla-bound --print-clang-args || true; } | %FileCheck %s --check-prefix=ARGS
// ARGS: -fsanitize-trap=vla-bound
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/runtime_stack_none.c --cxx-flags=-fsanitize=vla-bound --cxx-flags=-fsanitize-trap=vla-bound -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/runtime_stack_hook.c --cxx-flags=-fsanitize=vla-bound --cxx-flags=-fsanitize-trap=vla-bound -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 0 5 1048576
