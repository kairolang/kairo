// An operand computed ahead of the node that takes it, by a lowering that
// keeps it for a reason other than its order among the arguments: an argument
// of '@create' ahead of one that may panic. The local that holds it ends what it holds and the call makes no
// second object, though the move is member-wise.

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

    fn Buf(self, n: i32) {
        self.n = n
    }

    @move fn Buf(self, other: Self) = default

    fn op finally(self) {
        if self.n != 0 {
            ends += 1
        }
    }

    pub fn op == (const self, const o: Self) -> bool {
        return self.n == o.n
    }

    pub fn hash(const self, @inout h: Hasher) {
        self.n.hash(&h)
    }
}

class Sum {
    pub var k: i32

    fn Sum(self, b: Buf, k: i32) {
        self.k = b.n + k
    }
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

fn assigned() panic -> i32 {
    var b = Buf(1)
    var p = @create Sum(b, ({ b = Buf(0); may(2) }))
    return p->k
}

fn main() -> i32 {
    var b = try assigned() catch => 0
    println(f"assigned {b}, ended {ends}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: assigned 3, ended 1
