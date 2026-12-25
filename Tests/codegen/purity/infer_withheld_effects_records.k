// Declaring a record without a value runs its constructor, alone or inside an
// array, a tuple or another record, so two calls that declare one run it twice.
import std::io::println

var made: i32 = 0

struct R {
    var v: i32
    fn R(self) {
        made += 1
        self.v = made
    }
}

struct W { var r: R }

@pure fn alone() -> i32 {
    var r: R
    return r.v
}

@pure fn in_array() -> i32 {
    var r: [R; 2]
    return r[1].v
}

@pure fn in_tuple() -> i32 {
    var t: (R, i32)
    return t.0.v
}

@pure fn in_record() -> i32 {
    var w: W
    return w.r.v
}

fn main() -> i32 {
    made = 0
    alone()
    alone()
    println(f"alone {made}")

    made = 0
    in_array()
    in_array()
    println(f"in an array {made}")

    made = 0
    in_tuple()
    in_tuple()
    println(f"in a tuple {made}")

    made = 0
    in_record()
    in_record()
    println(f"in a record {made}")
    return 0
}

// CHECK: alone 2
// CHECK: in an array 4
// CHECK: in a tuple 2
// CHECK: in a record 2

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe --cache-dir %t.d/infer
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -fno-infer-purity -o %t.exe --cache-dir %t.d/off
// RUN: %t.exe | %FileCheck %s
