// A member of a fixed array's slice view, called on an array field of a
// temporary: the view is over the temporary, which lives to the end of the
// full-expression.

import std::io::println

class Four {
    pub var b: [u8; 4] = [7, 8, 9, 10]
    fn Four(self) { }
    fn op finally(self) {
        println("gone")
    }
}

struct Outer {
    var f: Four          = Four()
    var g: [[i32; 2]; 3] = [[1, 2], [3, 4], [5, 6]]
}

fn four() -> Four {
    return Four()
}

fn outer() -> Outer {
    return Outer { }
}

fn sum(const s: [const u8;]) -> i32 {
    var t: i32 = 0
    for x in s {
        t += x
    }

    return t
}

fn main() -> i32 {
    println(f"{Four().b.size()}")
    println(f"{four().b.is_empty()}")
    println(f"{outer().f.b.size() + outer().g.size()}")
    println(f"{sum(four().b)}")
    var keep = Four()
    println(f"{keep.b.size()} {(&keep)->b.size()}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      gone
// CHECK-NEXT: 4
// CHECK-NEXT: gone
// CHECK-NEXT: false
// CHECK-NEXT: gone
// CHECK-NEXT: gone
// CHECK-NEXT: 7
// CHECK-NEXT: gone
// CHECK-NEXT: 34
// CHECK-NEXT: 4 4
// CHECK-NEXT: gone
