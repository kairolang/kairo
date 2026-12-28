// An operand bound ahead of the node that takes it ends once, whichever node
// that is: a call through a 'fn' value, a record or a payload whose later
// field may panic, a constructor under '@create'. Buf's move is member-wise.
// An operand that leaves early ends the bound value, once.

import std::io::println

var ends: i32 = 0

class Err {
    fn Err(self) { }

    fn op panic (const self) -> string {
        return "err"
    }
}

/// The value 0 stands for nothing held, every other end is counted.
class Buf {
    pub var n: i32

    fn Buf(self) {
        self.n = 0
    }

    fn Buf(self, n: i32) {
        self.n = n
    }

    @move fn Buf(self, other: Self) = default

    fn op finally(self) {
        if self.n != 0 {
            ends += 1
        }
    }
}

class Sum {
    pub var k: i32

    fn Sum(self, b: Buf, k: i32) {
        self.k = b.n + k
    }
}

class Look {
    pub var k: i32

    fn Look(self, const b: Buf, k: i32) {
        self.k = b.n + k
    }
}

struct Rec {
    pub var b: Buf
    pub var k: i32
}

enum Pay {
    None,
    Two { b: Buf, k: i32 },
}

fn make(n: i32) -> Buf {
    return Buf(n)
}

fn may(n: i32) panic -> i32 {
    if n > 7 {
        panic Err()
    }

    return n
}

fn add(b: Buf, k: i32) -> i32 {
    return b.n + k
}

fn value_moved(n: i32) panic -> i32 {
    var f: fn(Buf, i32) -> i32 = add
    var b                      = Buf(1)
    return f(b, ({ b = Buf(0); may(n) }))
}

fn create(n: i32) panic -> i32 {
    var p = @create Sum(make(1), may(n))
    var r = p->k
    @destroy p
    return r
}

fn create_moved(n: i32) panic -> i32 {
    var b = Buf(1)
    var p = @create Sum(b, ({ b = Buf(0); may(n) }))
    var r = p->k
    @destroy p
    return r
}

fn create_lent(n: i32) panic -> i32 {
    var p = @create Look(make(1), may(n))
    var r = p->k
    @destroy p
    return r
}

fn create_record(n: i32) panic -> i32 {
    var p = @create Rec{b: make(1), k: may(n)}
    var r = p->b.n + p->k
    @destroy p
    return r
}

fn create_record_moved(n: i32) panic -> i32 {
    var b = Buf(1)
    var p = @create Rec{b: b, k: ({ b = Buf(0); may(n) })}
    var r = p->b.n + p->k
    @destroy p
    return r
}

fn read(const x: Pay) -> i32 {
    match x {
        case .Two(const b, const k) {
            return b.n + k
        }
        default { return 0 }
    }
}

fn payload(n: i32) panic -> i32 {
    var x = Pay::Two { b: make(1), k: may(n) }
    return read(x)
}

fn payload_moved(n: i32) panic -> i32 {
    var b = Buf(1)
    var x = Pay::Two { b: b, k: ({ b = Buf(0); may(n) }) }
    return read(x)
}

fn row(const name: string, got: i32) {
    println(f"{name}: {got}, ended {ends}")
    ends = 0
}

fn main() -> i32 {
    row("value moved left", try value_moved(9) catch => 0)
    row("create left", try create(9) catch => 0)
    row("create moved", try create_moved(2) catch => 0)
    row("create moved left", try create_moved(9) catch => 0)
    row("create lent", try create_lent(2) catch => 0)
    row("create lent left", try create_lent(9) catch => 0)
    row("record left", try create_record(9) catch => 0)
    row("record moved left", try create_record_moved(9) catch => 0)
    row("payload left", try payload(9) catch => 0)
    row("payload moved left", try payload_moved(9) catch => 0)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: value moved left: 0, ended 1
// CHECK: create left: 0, ended 1
// CHECK: create moved: 3, ended 1
// CHECK: create moved left: 0, ended 1
// CHECK: create lent: 3, ended 1
// CHECK: create lent left: 0, ended 1
// CHECK: record left: 0, ended 1
// CHECK: record moved left: 0, ended 1
// CHECK: payload left: 0, ended 1
// CHECK: payload moved left: 0, ended 1
