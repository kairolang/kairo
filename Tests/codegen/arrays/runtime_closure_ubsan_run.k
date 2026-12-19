// A closure that declares a runtime array is a function of its own: its
// stack storage, 0 bytes for an empty array or one on the heap, is out of
// -fsanitize=vla-bound's reach as a named function's is.

import std::io

@no_inline
fn len_of(x: usize) -> usize {
    return x
}

fn main() -> i32 {
    var k = len_of(2)
    var plain = fn (n: usize) -> usize {
        var a: [u8; n]
        return a.size()
    }

    var held = fn (n: usize) -> usize {
        var a: [u8; n]
        return a.size() + k
    }

    io::println(
        f"{plain(len_of(0))} {plain(len_of(5))} {held(len_of(0))} {held(len_of(1 << 20))}",
    )

    return 0
}

// --- lit wiring ---
// REQUIRES: host-linux
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/runtime_stack_none.c --cxx-flags=-fsanitize=vla-bound --cxx-flags=-fsanitize-trap=vla-bound -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/runtime_stack_hook.c --cxx-flags=-fsanitize=vla-bound --cxx-flags=-fsanitize-trap=vla-bound -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 0 5 2 1048578
