// `[x; N]` for an array field fills every element, in a literal of a
// struct that declares a constructor as in one of a struct that does not.

import std::io::println

struct Agg {
    var a: [i32; 3]
}

struct Ctor {
    var a: [i32; 3]
    var n: i32

    fn Ctor(self) {
        self.n = 0
    }
}

fn main() -> i32 {
    var a = Agg { a: [7; 3] }
    var c = Ctor { a: [7; 3], n: 1 }
    println(f"agg {a.a[0]}{a.a[1]}{a.a[2]}")
    println(f"ctor {c.a[0]}{c.a[1]}{c.a[2]} {c.n}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: {{^}}agg 777{{$}}
// CHECK-NEXT: {{^}}ctor 777 1{{$}}
