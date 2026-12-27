// A positional argument after a named one is legal and binds to the first
// parameter no name gives; the lint names it, once per call, and the fix-it
// writes the positional arguments first. Where that would change the order of
// two effects, or part a comment or a
// parenthesis from its argument, there is no fix-it. A call
// that writes them first, names every argument or stands in a macro's body is
// not warned

fn sub(a: i32, b: i32) -> i32 { return a - b }
fn three(a: i32, b: i32, c: i32) -> i32 { return a * 100 + b * 10 + c }

macro swapped!(x) { sub(b: x, 3) }

class Point {
    pub var x: i32
    pub var y: i32
    fn Point(self, x: i32, y: i32) { self.x = x; self.y = y }
    fn moved(self, dx: i32, dy: i32) -> i32 { return self.x + dx + dy }
}

fn main() -> i32 {
    var a = sub(b: 1, 3)
    // CHECK: argument_order_lint.k:[[@LINE-1]]:23: warning [SC521W]: a positional argument follows a named one; it goes to the first parameter that no name gives
    // CHECK-NEXT: fix-it:"{{.*}}":{[[@LINE-2]]:17-[[@LINE-2]]:24}:"3, b: 1"
    var b = three(c: 1, 2, 3)
    // CHECK: argument_order_lint.k:[[@LINE-1]]:25: warning [SC521W]
    // CHECK-NEXT: fix-it:"{{.*}}":{[[@LINE-2]]:19-[[@LINE-2]]:29}:"2, 3, c: 1"
    var p = Point(y: 1, 2)
    // CHECK: argument_order_lint.k:[[@LINE-1]]:25: warning [SC521W]
    // CHECK-NEXT: fix-it:"{{.*}}":{[[@LINE-2]]:19-[[@LINE-2]]:26}:"2, y: 1"
    var c = p.moved(dy: 1, 2)
    // CHECK: argument_order_lint.k:[[@LINE-1]]:28: warning [SC521W]
    // CHECK-NEXT: fix-it:"{{.*}}":{[[@LINE-2]]:21-[[@LINE-2]]:29}:"2, dy: 1"
    var i = 1
    a += sub(b: ++i, i * 10)
    // CHECK: argument_order_lint.k:[[@LINE-1]]:22: warning [SC521W]
    a += sub(b: i, i * 10)
    // CHECK: argument_order_lint.k:[[@LINE-1]]:20: warning [SC521W]
    // CHECK-NEXT: fix-it:"{{.*}}":{[[@LINE-2]]:14-[[@LINE-2]]:26}:"i * 10, b: i"
    a += sub(b: 1, p.moved(1, 2))
    // CHECK: argument_order_lint.k:[[@LINE-1]]:20: warning [SC521W]
    a += sub(
        b: 1, // the smaller one
        3,
    )
    // CHECK: argument_order_lint.k:[[@LINE-2]]:9: warning [SC521W]
    a += sub(b: 1, i * (i + 1))
    // CHECK: argument_order_lint.k:[[@LINE-1]]:20: warning [SC521W]
    a += sub(b: (1), (3))
    // CHECK: argument_order_lint.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC521W]
    a += sub(b: 1, 3,)
    // CHECK: argument_order_lint.k:[[@LINE-1]]:20: warning [SC521W]
    // CHECK-NEXT: fix-it:"{{.*}}":{[[@LINE-2]]:14-[[@LINE-2]]:21}:"3, b: 1"
    a += three(b: 1, 3, c: 2)
    // CHECK: argument_order_lint.k:[[@LINE-1]]:22: warning [SC521W]
    // CHECK-NEXT: fix-it:"{{.*}}":{[[@LINE-2]]:16-[[@LINE-2]]:23}:"3, b: 1"
    a += swapped!(3)
    var d = sub(3, b: 1)
    var e = sub(b: 1, a: 3)
    var f = sub(3, 1)
    return a + b + c + d + e + f
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --implicit-check-not="warning [" --implicit-check-not="error [" --implicit-check-not="fix-it:"
