// A safe and an unsafe function with the same parameter types are two
// overloads: `unsafe` is an axis of its own. A bare call runs the safe one,
// `unsafe f(x)` the unsafe one, for free functions, methods and virtual
// methods, whose overrides pair up side by side. Which one ran is printed.

import std::io::println

fn sort(data: [i32]) -> [i32] { println("sort stable"); return data }
fn sort(data: [i32]) unsafe -> [i32] { println("sort unstable"); return data }

class Box {
    pub var v: i32 = 1
    fn get(self) -> i32 { println("get safe"); return self.v }
    fn get(self) unsafe -> i32 { println("get unsafe"); return self.v }
}

class Shape {
    pub var s: i32 = 0
    virtual fn area(self) -> i32 { println("Shape safe"); return 1 }
    virtual fn area(self) unsafe -> i32 { println("Shape unsafe"); return 2 }
}

class Square derives Shape {
    override fn area(self) -> i32 { println("Square safe"); return 3 }
    override fn area(self) unsafe -> i32 { println("Square unsafe"); return 4 }
}

fn via(p: *Shape) {
    var a = p->area()
    var b = unsafe p->area()
}

fn main() -> i32 {
    var a = sort([3, 1, 2])
    var b = unsafe sort([3, 1, 2])
    var x = Box()
    var c = x.get()
    var d = unsafe x.get()
    var sh = Shape()
    via(&sh)
    var sq = Square()
    via(&sq)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG-NOT: {{.}}
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
// RUN: %t.exe | %FileCheck %s
// CHECK: sort stable
// CHECK-NEXT: sort unstable
// CHECK-NEXT: get safe
// CHECK-NEXT: get unsafe
// CHECK-NEXT: Shape safe
// CHECK-NEXT: Shape unsafe
// CHECK-NEXT: Square safe
// CHECK-NEXT: Square unsafe
