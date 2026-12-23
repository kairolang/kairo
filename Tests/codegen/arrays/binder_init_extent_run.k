// Storage is left uninitialized for a loop to fill, and a runtime array's
// extent is folded to a constant, only where nothing can write the variable
// the proof rests on.

import std::io::println

extend i32 {
    fn first(self) {
        self = 0
    }
}

extend usize {
    fn nine(self) {
        self = 9
    }
}

@no_inline
fn dirty() -> i32 {
    var a: [i32; 64] = [77; 64]
    var s            = 0
    for i in 0..64 {
        s += a[i]
    }

    return s
}

@no_inline
fn filled() -> i32 {
    var a: [i32; 32]
    for i in 0..32 {
        i32::first(i)
        a[i] = 1
    }

    var s = 0
    for i in 0..32 {
        s += a[i]
    }

    return s
}

@no_inline
fn extent() -> usize {
    var n: usize = 4
    usize::nine(n)
    var a: [i32; n]
    a[n - 1] = 8
    return a.size()
}

fn main() -> i32 {
    var d = dirty()
    println(f"filled {filled()}")
    println(f"extent {extent()}")
    return if d == 77 * 64 => 0 else => 1
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: filled 1
// CHECK-NEXT: extent 9
