// A by-value parameter of a generic function is assigned from another one
// after a branch that did not give it away: both values end once, with the
// function in this file and in another one.

import self::inputs::param_assigned_generic_lib::*
import std::io::println

var ends: [i32; 9] = [0; 9]

class Tag {
    pub var id: i32

    fn Tag(self, id: i32) {
        self.id = id
    }

    @move fn Tag(self, other: Self) = default

    fn op finally(self) {
        ends[self.id as usize] += 1
    }
}

@no_inline
fn <T> sink(t: T) { }

fn <T> assign(a: T, b: T, take: bool) {
    if take {
        sink<T>(a)
    }

    a = b
}

fn main() -> i32 {
    assign<Tag>(Tag(1), Tag(2), false)
    println(f"same file: {ends[1]} {ends[2]}")

    assign_far<Tag>(Tag(3), Tag(4), false)
    println(f"other file: {ends[3]} {ends[4]}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: same file: 1 1
// CHECK-NEXT: other file: 1 1
