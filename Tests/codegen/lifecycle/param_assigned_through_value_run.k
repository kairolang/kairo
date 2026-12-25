// A by-value parameter is given a new value on a path where it was not given
// away, in a function called through a function value and in a closure, with
// a local that is given away at the call. The value the parameter held ends
// once. The new value is number 0, which nothing counts.

import std::io::println

var ends: [i32; 3] = [0; 3]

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
fn sink(t: Tag) { }

fn assign(a: Tag, take: bool) {
    if take {
        sink(a)
    }

    a = Tag(0)
}

fn main() -> i32 {
    {
        var a = Tag(1)
        var f = assign
        f(a, false)
    }

    println(f"value: {ends[1]}")

    {
        var a = Tag(2)
        var f = fn (x: Tag, take: bool) {
            if take {
                sink(x)
            }

            x = Tag(0)
        }

        f(a, false)
    }

    println(f"closure: {ends[2]}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: value: 1
// CHECK-NEXT: closure: 1
