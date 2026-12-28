// `eval for a in args` over `...args: T`: one copy of the body per argument,
// each with that argument's type. The value of `a` is a run-time value.

import std::io

interface Num {
    fn num(const self) -> i64
}

extend i32 impl Num {
    fn num(const self) -> i64 {
        return self
    }
}

extend i64 impl Num {
    fn num(const self) -> i64 {
        return self
    }
}

extend u8 impl Num {
    fn num(const self) -> i64 {
        return self
    }
}

fn <...T> sizes(...args: T) -> i32 {
    var n: i32 = 0
    eval for a in args {
        n += sizeof a as i32
    }

    return n
}

// a value known only at run time, and a write to a local around the loop
fn <...T impl Num> total(...args: T) -> i64 {
    var n: i64 = 0
    eval for a in args {
        if a.num() < 0 {
            continue
        }

        if a.num() > 100 {
            break
        }

        n += a.num()
    }

    return n
}

fn <...T impl Num> first_big(...args: T) -> i64 {
    eval for a in args {
        if a.num() > 10 {
            return a.num()
        }
    }

    return -1
}

// in another one over the same pack, and beside a loop over constants
fn <...T> pairs(...args: T) -> i32 {
    var n: i32 = 0
    eval for a in args {
        eval for b in args {
            eval if typeof b == i32 {
                n += 1
            }
        }

        eval for i in 0..2 {
            n += 10
        }
    }

    return n
}

class <T> Sink {
    pub var n: i32
    pub fn Sink(self) {
        self.n = 0
    }

    pub fn <...U> take(self, ...items: U) {
        eval for _ in items {
            self.n += 1
        }
    }
}

// in an `eval fn`, at compile time
eval fn <...T> count(...args: T) -> i32 {
    var n: i32 = 0
    eval for a in args {
        n += 1
    }

    return n
}

eval COUNT: i32 = count(1, true, 2.5)

fn main() -> i32 {
    var x: i32 = 7
    var y: i64 = -3
    x += 1
    io::println(f"{sizes(5, true, 2.5)} {sizes()}")
    io::println(f"{total(x, y, 4 as u8, 300, 9)}")
    io::println(f"{first_big(x, 12 as i64, 40)} {first_big(x)}")
    io::println(f"{pairs(1, true, 2)}")
    var s = Sink<i32>()
    s.take(1, true)
    s.take()
    io::println(f"{s.n} {COUNT}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      13 0
// CHECK-NEXT: 12
// CHECK-NEXT: 12 -1
// CHECK-NEXT: 66
// CHECK-NEXT: 2 3
