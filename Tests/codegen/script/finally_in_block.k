// `finally()` on a local of a block among a script's top-level statements,
// which are the body of the program's `main` (modules.mdx, Scripts): the
// destructor runs at the call and the block's end does not run it again,
// and a whole assignment after it builds a new value in place, which the
// block's end destroys (classes-lifecycle.mdx, Running cleanup early).
import std::io::println

var made: i32 = 0
var gone: i32 = 0

class Res {
    var id: i32 = 0
    fn Res(self, id: i32) {
        self.id = id
        made += 1
    }
    @move fn Res(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }
    fn op finally(self) {
        gone += 1
        println(f"~Res {self.id}")
    }
}

if made == 0 {
    var r = Res(1)
    r.finally()
    println("after 1")
}

for i in 0..2 {
    var r = Res(10 + i)
    if i == 0 { r.finally() }
    println(f"iteration {i}")
}

{
    var r = Res(2)
    r.finally()
    r = Res(3)
    println(f"rebuilt {r.id}")
}

println(f"made {made} gone {gone}")
return made - gone

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d/k
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      ~Res 1
// CHECK-NEXT: after 1
// CHECK-NEXT: ~Res 10
// CHECK-NEXT: iteration 0
// CHECK-NEXT: iteration 1
// CHECK-NEXT: ~Res 11
// CHECK-NEXT: ~Res 2
// CHECK-NEXT: rebuilt 3
// CHECK-NEXT: ~Res 3
// CHECK-NEXT: made 5 gone 5
// CHECK-EMPTY:
