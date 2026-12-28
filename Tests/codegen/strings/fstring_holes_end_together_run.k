// A temporary made in a hole of an f-string lives to the end of the statement
// the f-string stands in, as any other temporary does: through the call that
// takes the text, and past the arguments and the fields written after it. The
// last one made ends first.

import std::io::println

class Lock {
    var n: i32

    fn Lock(self, n: i32) {
        self.n = n
    }

    fn op finally(self) {
        println(f"release {self.n}")
    }

    fn id(const self) -> i32 {
        return self.n
    }
}

struct P {
    var a: string
    var b: i32
}

fn show(const text: string, n: i32) {
    println(f"{text} then {n}")
}

fn say(n: i32) -> i32 {
    println(f"say {n}")
    return n
}

fn main() -> i32 {
    println(f"holding {Lock(1).id()}")
    println("-")
    show(f"{Lock(1).id()} {Lock(2).id()} {Lock(3).id()}", Lock(4).id())
    println("-")
    var s = f"holding {Lock(5).id()}"
    println(s)
    var t = P { a: f"{Lock(6).id()}", b: say(2) }
    println(f"{t.a} {t.b}")
    var u = f"{Lock(7).id()} {Lock(8).id()} {Lock(9).id()}"
    println(u)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      holding 1
// CHECK-NEXT: release 1
// CHECK-NEXT: -
// CHECK-NEXT: 1 2 3 then 4
// CHECK-NEXT: release 4
// CHECK-NEXT: release 3
// CHECK-NEXT: release 2
// CHECK-NEXT: release 1
// CHECK-NEXT: -
// CHECK-NEXT: release 5
// CHECK-NEXT: holding 5
// CHECK-NEXT: say 2
// CHECK-NEXT: release 6
// CHECK-NEXT: 6 2
// CHECK-NEXT: release 9
// CHECK-NEXT: release 8
// CHECK-NEXT: release 7
// CHECK-NEXT: 7 8 9
