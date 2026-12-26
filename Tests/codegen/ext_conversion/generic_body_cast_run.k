// In a generic body a cast takes the conversion that a generic extension gives
// the instance, as the same cast does in concrete code. Where the extension's
// clause is false for the instance, the target's constructor takes the value.
// XFAIL: *
// Waits on a cast that an instance decides: the cast is written as the
// target's construction, which no extension takes part in.

import std::io::println

struct <T> Box {
    var v: T
}

extend <T> Box<T> impl ToString {
    pub fn op as (const self) -> string {
        return "box"
    }
}

fn <T> box_text(const v: Box<T>) -> string {
    return v as string
}

fn <T> list_text(const v: [T]) -> string {
    return v as string
}

fn <T impl Hash> set_text(const v: {T}) -> string {
    return v as string
}

fn main() -> i32 {
    println(box_text(Box<i32> { v: 1 }))

    var n: [i32] = [1, 2]
    println(list_text(n))
    println(n as string)

    var b: [u8] = [65, 66]
    println(list_text(b))

    var s: {i32} = {7}
    println(set_text(s))
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: box
// CHECK-NEXT: [1, 2]
// CHECK-NEXT: [1, 2]
// CHECK-NEXT: AB
// CHECK-NEXT: {7}
