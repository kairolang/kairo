// A builtin or pointer value built under an arm of an `if` in the header of a
// `for` loop and passed to a generic `const T` parameter (a C++ `const T&`)
// lives until the loop ends: the generator reads it on every step. The plain
// header is the control. `clobber` reuses the stack between steps, so a
// value that ended with the header's declaration reads as garbage at -O2.

import std::io

fn <T> repeat(const v: T, k: i32) -> yield T {
    for var i = 0; i < k; i++ {
        yield v
    }
}

fn clobber(n: i32) -> i32 {
    var junk: [i32; 64]
    for var j: usize = 0; j < 64; j++ {
        junk[j] = n
    }

    return junk[n as usize % 64]
}

fn if_arm(c: bool, k: i32) -> i32 {
    var sum = 0
    for x in (if c => repeat<i32>(k + 2, 3) else => repeat<i32>(k - 2, 1)) {
        sum += x + clobber(777) - 777
    }

    return sum
}

fn same(p: *const i32) -> *const i32 {
    return p
}

fn ptr_arm(c: bool, p: *const i32) -> i32 {
    var sum = 0
    for q in (if c => repeat<*const i32>(same(p), 2) else => repeat<*const i32>(p, 0)) {
        sum += *q + clobber(777) - 777
    }

    return sum
}

fn plain(k: i32) -> i32 {
    var sum = 0
    for x in repeat<i32>(k + 2, 3) {
        sum += x + clobber(777) - 777
    }

    return sum
}

fn main() -> i32 {
    var v = 9
    io::println(f"if {if_arm(true, 3)} {if_arm(false, 3)}")
    io::println(f"ptr {ptr_arm(true, const &v)}")
    io::println(f"plain {plain(3)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.O2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo -O2 %s -o %t.O2.exe --cache-dir %t.d
// RUN: %t.O2.exe | %FileCheck %s
// CHECK: if 15 1
// CHECK: ptr 18
// CHECK: plain 15
