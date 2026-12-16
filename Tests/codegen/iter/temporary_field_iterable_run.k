// `for x in make().xs`: a field of a temporary is read in the temporary, which
// lives until the loop ends and is destroyed once. The field is an array, a
// move-only vector or a record with `op in`; none of them is copied.

import std::io::println

class Walk {
    pub var from: i32 = 5

    fn Walk(self) { }

    @copy fn Walk(self, other: Self) = delete

    pub fn op in (const self) -> yield i32 {
        yield self.from
        yield self.from + 1
    }

    fn op finally(self) {
        self.from = -1
    }
}

class Box {
    pub var a: [u8; 3]     = [7, 8, 9]
    pub var s: [string; 2]
    pub var v: [i32]
    pub var w: Walk

    fn Box(self) {
        self.s = ["p", "q"]
        self.v = [1, 2]
    }

    @copy fn Box(self, other: Self) = delete

    fn op finally(self) {
        println("end")
    }
}

class Outer {
    pub var b: Box

    fn Outer(self) { }

    @copy fn Outer(self, other: Self) = delete
}

class <T, eval N: usize> Row {
    pub var r: [T; N]

    fn Row(self) { }
}

fn make() -> Box {
    return Box()
}

fn first() -> i32 {
    for x in make().a {
        return x
    }

    return 0
}

fn main() -> i32 {
    for x in Box().a {
        println(f"a {x}")
    }

    for const x in make().s {
        println(f"s {x}")
    }

    for x in make().v {
        println(f"v {x}")
    }

    for x in make().w {
        println(f"w {x}")
    }

    for x in Outer().b.a {
        if x == 8 {
            break
        }

        println(f"o {x}")
    }

    println(f"{first()}")
    for x in Row<i32, 2>().r {
        println(f"r {x}")
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      a 7
// CHECK-NEXT: a 8
// CHECK-NEXT: a 9
// CHECK-NEXT: end
// CHECK-NEXT: s p
// CHECK-NEXT: s q
// CHECK-NEXT: end
// CHECK-NEXT: v 1
// CHECK-NEXT: v 2
// CHECK-NEXT: end
// CHECK-NEXT: w 5
// CHECK-NEXT: w 6
// CHECK-NEXT: end
// CHECK-NEXT: o 7
// CHECK-NEXT: end
// CHECK-NEXT: end
// CHECK-NEXT: 7
// CHECK-NEXT: r 0
// CHECK-NEXT: r 0
