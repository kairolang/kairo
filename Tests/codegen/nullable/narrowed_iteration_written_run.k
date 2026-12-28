// Loops over a proven nullable that stay accepted: a write of null on a path
// that does not come back to the loop, a body that calls but cannot reach the
// iterable or what holds it, and every form that reads a fixed array

import std::io::println

fn fixed() -> [i32; 3]? {
    return [7, 8, 9]
}

struct Row {
    pub var arr: [i32; 2] = [1, 2]
}

class Table {
    pub var row: Row? = null

    pub fn Table(self) {
        self.row = Row()
    }

    pub fn walk(self) {
        if self.row? {
            for x in self.row.arr {
                println(f"self {x}")
            }
        }
    }
}

class Holder {
    pub var items: [i32; 3]? = null

    pub fn Holder(self) {
        self.items = fixed()
    }

    pub fn walk(self) {
        if self.items? {
            for x in self.items {
                println(f"field {x}")
            }
        }
    }
}

fn then_break() {
    var g? = fixed()
    if g? {
        for x in g {
            if x == 8 {
                g = null
                break
            }

            println(f"break {x}")
        }
    }

    println(f"{g?}")
}

fn break_beside_continue() {
    var g? = fixed()
    if g? {
        for x in g {
            if x == 8 {
                g = null
                break
            }

            println(f"continue {x}")
            continue
        }
    }
}

fn break_outer() {
    var g? = fixed()
    if g? {
        outer: for x in g {
            for y in 0..2 {
                println(f"outer {x} {y}")
                g = null
                break outer
            }
        }
    }
}

// The inner loop is left, and the next one is entered after a new check
fn continue_past_the_reader() {
    outer: for i in 0..2 {
        var g? = fixed()
        if g? {
            for x in g {
                println(f"inner {i} {x}")
                g = null
                continue outer
            }
        }
    }
}

fn by_value(g: [i32; 3]?) {
    if g? {
        for x in g {
            println(f"param {x}")
        }
    }
}

fn by_row(h: Row?) {
    if h? {
        for x in h.arr {
            println(f"row {x}")
        }
    }
}

fn forms() {
    var g? = fixed()
    if g? {
        for x in g {
            println(f"x {x}")
        }

        for *x in g {
            *x += 10
        }

        for x in g {
            println(f"w {x}")
        }

        println(f"{17 in g} {7 in g}")
    }
}

fn main() -> i32 {
    then_break()
    break_beside_continue()
    break_outer()
    continue_past_the_reader()
    var h = Holder()
    h.walk()
    by_value(fixed())
    by_row(Row())
    var t = Table()
    t.walk()
    forms()
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: break 7
// CHECK-NEXT: false
// CHECK-NEXT: continue 7
// CHECK-NEXT: outer 7 0
// CHECK-NEXT: inner 0 7
// CHECK-NEXT: inner 1 7
// CHECK-NEXT: field 7
// CHECK-NEXT: field 8
// CHECK-NEXT: field 9
// CHECK-NEXT: param 7
// CHECK-NEXT: param 8
// CHECK-NEXT: param 9
// CHECK-NEXT: row 1
// CHECK-NEXT: row 2
// CHECK-NEXT: self 1
// CHECK-NEXT: self 2
// CHECK-NEXT: x 7
// CHECK-NEXT: x 8
// CHECK-NEXT: x 9
// CHECK-NEXT: w 17
// CHECK-NEXT: w 18
// CHECK-NEXT: w 19
// CHECK-NEXT: true false
// CHECK-NOT: {{.}}
