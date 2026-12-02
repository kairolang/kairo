// lldb shows Kairo values through the formatters kairo-lldb loads: nullables,
// containers, strings, tuples and ADT enums by value, and `step` walks past the
// builtin library into the next user function.
//
// REQUIRES: lldb
// RUN: rm -f %t.exe
// RUN: %kairo -g -O0 %s -o %t.exe
// RUN: %kairo-lldb -x -b %t.exe -o 'b stop' -o run -o up -o 'frame variable' -o 'p maybe' -o 'p s' | FileCheck %s
// RUN: %kairo-lldb -x -b %t.exe -o 'b via' -o run -o step -o step -o step -o step -o step -o step | FileCheck %s --check-prefix=STEP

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

// CHECK: ) maybe = 7
// CHECK: ) none = null
// CHECK: ) nums = size=3 {
// CHECK-NEXT:   [0] = 1
// CHECK-NEXT:   [1] = 2
// CHECK-NEXT:   [2] = 3
// CHECK-NEXT: }
// CHECK: ) empty = size=0
// CHECK: ) sl = size=3 {
// CHECK: ) ages = size=2 {
// CHECK-NEXT:   ["ann"] = 31
// CHECK-NEXT:   ["bob"] = 42
// CHECK-NEXT: }
// CHECK: ) set = size=2 {
// CHECK-NEXT:   [0] = 5
// CHECK-NEXT:   [1] = 6
// CHECK-NEXT: }
// CHECK: ) lit = "kairo"
// CHECK: ) heap = "kairo on the heap, long enough to allocate"
// CHECK: ) pair = ("kairo on the heap, long enough to allocate", 9) {
// CHECK-NEXT:   0 = "kairo on the heap, long enough to allocate"
// CHECK-NEXT:   1 = 9
// CHECK-NEXT: }
// CHECK: ) s = Shape::Rect { w: 3, h: 4 } {
// CHECK-NEXT:   w = 3
// CHECK-NEXT:   h = 4
// CHECK-NEXT: }
// CHECK: ) c = Shape::Circle { radius: 1.5 } {
// CHECK: ) e = Shape::Empty
// CHECK: ) np = null
// CHECK: ) cp = Green
// CHECK: ) cn = null
// CHECK: ) sp = Shape::Rect { w: 1, h: 2 } {
// CHECK-NEXT:   w = 1
// CHECK-NEXT:   h = 2
// CHECK-NEXT: }
// CHECK: ) sn = null
// CHECK: (lldb) p maybe
// CHECK-NEXT: ) 7
// CHECK: (lldb) p s
// CHECK-NEXT: ) Shape::Rect { w: 3, h: 4 } {

// Stepping through via reaches stop without stopping in the nullable's
// builtin members (is_null, the value accessor) on the way. The step count
// allows for the several line rows a `??` takes.
// STEP: (lldb) step
// STEP-NOT: frame #0: {{.* at module[.]k:}}
// STEP: frame #0: {{.*}}stop(n=7) at
