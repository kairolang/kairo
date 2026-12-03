// gdb shows Kairo values through the printers kairo-gdb loads: nullables,
// containers, strings, tuples and ADT enums by value, and `step` walks past the
// builtin library into the next user function.
//
// REQUIRES: gdb
// RUN: rm -f %t.exe
// RUN: %kairo -g -O0 %s -o %t.exe
// RUN: %kairo-gdb -nx -batch %t.exe -ex 'break stop' -ex run -ex up -ex 'info locals' -ex 'p s' -ex 'p maybe' | FileCheck %s
// RUN: { %kairo-gdb -nx -batch %t.exe -ex 'break via' -ex run -ex step -ex step -ex step -ex step -ex step -ex step || true; } | FileCheck %s --check-prefix=STEP

enum Shape {
    Circle { radius: f64 },
    Rect { w: i32, h: i32 },
    Empty,
}

enum Color { Red, Green, Blue }

class Point {
    var x: i32
    var y: i32
}

fn stop(n: i32) -> i32 {
    return n + 1
}

fn via(m: i32?) -> i32 {
    var k = m ?? 0
    return stop(k)
}

fn main() -> i32 {
    var maybe: i32?          = 7
    var none:  i32?          = null
    var nums:  [i32]         = [1, 2, 3]
    var empty: [i32]         = []
    var sl:    [i32;]        = nums
    var ages:  {string: i32} = {"ann": 31, "bob": 42}
    var set:   {i32}         = {5, 6}
    var lit:   string        = "kairo"
    var heap         = lit.copy() + " on the heap, long enough to allocate"
    var pair         = (heap.copy(), 9)
    var s            = Shape::Rect { w: 3, h: 4 }
    var c            = Shape::Circle { radius: 1.5 }
    var e            = Shape::Empty
    var p            = Point { x: 10, y: 20 }
    var np:  *Point? = null
    var cp:  Color?  = Color::Green
    var cn:  Color?  = null
    var sp:  Shape?  = Shape::Rect { w: 1, h: 2 }
    var sn:  Shape?  = null
    var r            = stop(maybe ?? 0) + via(maybe) + nums[0] + sl[0] + p.x
    return r - r - 0
}

// CHECK: maybe = 7
// CHECK: none = null
// CHECK: nums = size=3 = {1, 2, 3}
// CHECK: empty = size=0
// CHECK: sl = size=3 = {1, 2, 3}
// CHECK: ages = size=2 = {["ann"] = 31, ["bob"] = 42}
// CHECK: set = size=2 = {5, 6}
// CHECK: lit = "kairo"
// CHECK: heap = "kairo on the heap, long enough to allocate"
// CHECK: pair = ("kairo on the heap, long enough to allocate", 9)
// CHECK: s = Shape::Rect { w: 3, h: 4 }
// CHECK: c = Shape::Circle { radius: 1.5 }
// CHECK: e = Shape::Empty
// CHECK: np = null
// CHECK: cp = {{.*}}Green
// CHECK: cn = null
// CHECK: sp = Shape::Rect { w: 1, h: 2 }
// CHECK: sn = null
// CHECK: $1 = Shape::Rect { w: 3, h: 4 }
// CHECK: $2 = 7

// Stepping through via reaches stop without stopping in the builtin library
// (the nullable's is_null and value accessor) on the way. The step count
// allows for the several line rows a `??` takes.
// STEP-NOT: {{[/][Ll]ib[/]builtin[/]}}
// STEP: stop (n=7) at
