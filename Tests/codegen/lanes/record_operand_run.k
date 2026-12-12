// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
//
// A record's own operator taking a lane vector is called when the record is
// the left operand beside a lane vector.

import std::io

struct W {
    var x: f32

    fn op + (self, o: __builtin_f32x4) -> f32 {
        return self.x + o[0] + o[3]
    }
}

fn main() -> i32 {
    var a: __builtin_f32x4 = [1.0, 2.0, 3.0, 4.0]
    var w                  = W { x: 10.0 }
    var s: f32             = w + a
    // CHECK: sum 15
    std::io::println(f"sum {s as i32}")
    return 0
}
