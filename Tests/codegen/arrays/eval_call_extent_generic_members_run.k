// In a generic body, a fixed array whose element is a type parameter and
// whose length is an eval call over no generic parameter
// (`[T; sized<i64>()]`) has its slice view's members: the length is the
// same for every instance, so `size()` and `is_empty()` read it at run
// time and `reverse()` runs on the array's own storage.

import std::io

eval fn <T> sized() -> usize {
    return 4
}

fn <T> count(v: T) -> usize {
    var a: [T; sized<i64>()] = [v, v, v, v]
    return a.size()
}

fn <T> empty(v: T) -> bool {
    var a: [T; sized<i64>()] = [v, v, v, v]
    return a.is_empty()
}

fn <T> last_after_reverse(v: T, w: T) -> T {
    var a: [T; sized<i64>()] = [v, w, w, w]
    a.reverse()
    return a[3]
}

fn main() -> i32 {
    io::println(f"count {count(1.5)} {count(7)}")
    io::println(f"empty {empty(2)}")
    io::println(f"reversed {last_after_reverse(5, 6)}")
    return count(3) as i32
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe > %t.out; test $? -eq 4
// RUN: %FileCheck %s --match-full-lines < %t.out
// CHECK:      count 4 4
// CHECK-NEXT: empty false
// CHECK-NEXT: reversed 5
