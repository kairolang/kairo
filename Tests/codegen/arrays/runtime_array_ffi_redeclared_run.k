// Two declarations of an `ffi "c"` function may write a parameter's extent
// differently. The definition's is the one a call checks, whichever declaration
// the call sees, so the arguments that one names are read ahead of the call.

import std::io::println

@no_inline
fn say(n: usize) -> usize {
    println(f"say {n}")
    return n
}

ffi "c" fn total(n: usize, m: usize, const a: [i32; n]) -> i32

ffi "c" fn sized(const s: string, m: usize, const a: [i32; m]) -> i32

fn early() -> i32 {
    var v = [1, 2, 3]
    return total(3, 3, v)
}

fn early_effect() -> i32 {
    var v = [1, 2, 3]
    return total(say(1), say(3), v)
}

fn early_string() -> i32 {
    var v = [4, 5, 6]
    return sized("abc", say(1), v)
}

ffi "c" fn total(first: usize, count: usize, const a: [i32; count]) -> i32 {
    var s = first as i32 * 10
    for x in a {
        s += x
    }

    return s
}

ffi "c" fn sized(const s: string, m: usize, const a: [i32; s.size()]) -> i32 {
    return a[a.size() - 1] * 10 + m as i32
}

fn main() -> i32 {
    var v = [1, 2, 3]
    println(f"early {early()}")
    println(f"early {early_effect()}")
    println(f"early {early_string()}")
    println(f"late {total(3, 3, v)}")
    println(f"late {total(say(1), say(3), v)}")
    println(f"late {sized("abc", say(1), v)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: early 36
// CHECK-NEXT: say 1
// CHECK-NEXT: say 3
// CHECK-NEXT: early 16
// CHECK-NEXT: say 1
// CHECK-NEXT: early 61
// CHECK-NEXT: late 36
// CHECK-NEXT: say 1
// CHECK-NEXT: say 3
// CHECK-NEXT: late 16
// CHECK-NEXT: say 1
// CHECK-NEXT: late 31
