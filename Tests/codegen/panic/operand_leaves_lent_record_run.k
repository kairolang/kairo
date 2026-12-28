// A labelled `break` or `continue` out of a loop's condition that lends a
// record written out of field order, whose fields cannot be moved: the record
// is built in storage of its own, which the jump leaves with the parts made so
// far ended.
import std::io::println

var ends: i32 = 0
var step: i32 = 0

class Part {
    pub var id: i32 = 0

    fn Part(self) { }

    fn Part(self, id: i32) {
        self.id = id
    }

    @copy fn Part(self, const other: Self) = delete
    @move fn Part(self, other: Self) = delete

    fn op finally(self) {
        ends = (ends * 10 + self.id) % 100003
    }
}

struct Pair {
    var n: i32
    var p: Part
    var q: Part
}

struct TooBig {
    fn op panic (const self) -> string {
        return "too big"
    }
}

fn small(x: i32) panic -> i32 {
    if x > 2 {
        panic TooBig()
    }

    return x
}

fn next() -> i32 {
    step += 1
    return step % 4
}

fn sum(const t: Pair) -> i32 {
    return t.n + t.p.id + t.q.id
}

fn plus(const a: Part, k: i32) -> i32 {
    return a.id + k
}

fn condition_break(x: i32) -> i32 {
    var r = 0
    step = x
    outer: while sum(
        Pair { q: Part(5), p: Part(try small(next()) catch => break outer), n: 1 },
    ) < 9 {
        r += 1
    }

    return r
}

fn condition_continue(x: i32) -> i32 {
    var r = 0
    step = x
    outer: while sum(
        Pair { q: Part(5), p: Part(try small(next()) catch => continue outer), n: 1 },
    ) < 8 {
        r += 1
    }

    return r
}

fn for_condition_continue(x: i32) -> i32 {
    var r = 0
    step = x
    outer: for var i = 0; sum(Pair { q: Part(i), p: Part(try small(next()) catch => continue outer), n: 1 }) < 6; i += 1 {
        r += 1
    }

    return r
}

fn body_break(x: i32) -> i32 {
    var r = 0
    outer: while sum(Pair { q: Part(1), p: Part(2), n: r }) < 9 {
        r += plus(Part(3), try small(x + r) catch => break outer)
    }

    return r
}

fn operand_catch(x: i32) -> i32 {
    var r = 0
    try {
        r = sum(Pair { q: Part(1), p: Part(small(x)), n: 3 })
    } catch {
        r = 50
    }

    return r
}

fn main() -> i32 {
    for x in 1..4 {
        ends = 0
        var a = condition_break(x)
        var b = condition_continue(x)
        println(f"own {x}: {a} {b} ends {ends}")
        ends = 0
        var c = for_condition_continue(x)
        var d = body_break(x)
        var e = operand_catch(x)
        println(f"for {x}: {c} {d} {e} ends {ends}")
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.0.exe %t.1.exe %t.2.exe %t.3.exe
// RUN: %kairo %s -O0 -o %t.0.exe --cache-dir %t.d0
// RUN: %t.0.exe | %FileCheck %s
// RUN: %kairo %s -O1 -o %t.1.exe --cache-dir %t.d1
// RUN: %t.1.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.2.exe --cache-dir %t.d2
// RUN: %t.2.exe | %FileCheck %s
// RUN: %kairo %s -O3 -o %t.3.exe --cache-dir %t.d3
// RUN: %t.3.exe | %FileCheck %s
// CHECK:      own 1: 1 0 ends 52552
// CHECK-NEXT: for 1: 3 4 5 ends 94170
// CHECK-NEXT: own 2: 0 2 ends 3487
// CHECK-NEXT: for 2: 2 5 6 ends 25135
// CHECK-NEXT: own 3: 3 2 ends 63935
// CHECK-NEXT: for 3: 4 0 50 ends 42027
