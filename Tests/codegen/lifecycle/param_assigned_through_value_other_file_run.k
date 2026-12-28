// A by-value parameter is given a new value on a path where it was not given
// away, in a function of another file called through a function value and in a
// closure over that file's class, with a local that is given away at the call.
// The value the parameter held ends once. The new value is number 0, which
// nothing counts.

import self::inputs::param_assigned_through_value_lib::*
import std::io::println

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
