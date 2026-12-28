// An f-string prints a value whose text comes from a generic extension: by its
// 'op as -> string', by its 'repr', and by a cast to string beside the hole.
// The extension's parameters are the receiver's arguments, whatever they are.

import std::io::println

struct <T> Box {
    var v: T
}

struct <T> Named {
    var v: T
}

struct <K, V> Pair {
    var k: K
    var v: V
}

extend <T> Box<T> impl ToString {
    pub fn op as (const self) -> string {
        return "box"
    }
}

extend <T> Named<T> impl Repr {
    pub fn repr(const self) -> string {
        return "named"
    }
}

extend <A impl ToString, B impl ToString> Pair<A, B> impl ToString {
    pub fn op as (const self) -> string {
        return (self.k as string) + "=" + (self.v as string)
    }
}

fn <T impl ToString> show(const x: T) -> string {
    return x as string
}

fn main() -> i32 {
    var b = Box<i32> { v: 1 }
    println(b as string)
    println(f"<{b}>")
    println(f"<{Box<string> { v: "s" }}>")

    var n = Named<f64> { v: 1.5 }
    println(f"{n} {n}")

    var p = Pair<i32, i64> { k: 3, v: 4 as i64 }
    println(f"{p}, {b:>5}")
    println(f"{show(p)} {show<Box<i32>>(b)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: box
// CHECK-NEXT: <box>
// CHECK-NEXT: <box>
// CHECK-NEXT: named named
// CHECK-NEXT: 3=4,   box
// CHECK-NEXT: 3=4 box
