// An assertion's message is an ordinary expression, evaluated where the
// assertion stands: a `return`, `break`, `continue` or `yield` in it, or a call
// that panics, acts on the function around it. The assertion then reports
// nothing, and what the function holds is destroyed on the way out

import std::io::println

struct Bad { var code: i32 }

class Held {
    var n: i32

    fn Held(self, n: i32) {
        self.n = n
    }

    @move fn Held(self, other: Self) = default

    fn op finally(self) {
        println(f"end {self.n}")
    }
}

fn may(k: i32) panic(Bad) -> string {
    if k > 50 {
        panic Bad { code: k }
    }

    return f"may {k}"
}

fn returned(k: i32) -> i32 {
    var h = Held(k)
    assert k < 3, ({
        if k > 5 { return k + 1 }
        "low".copy()
    })
    return 1
}

fn panicked(k: i32) panic(Bad) -> i32 {
    var h = Held(k)
    assert k < 3, may(k) + "!"
    return 1
}

fn caught(k: i32) -> i32 {
    return try panicked(k) catch e: Bad => e.code
}

fn <T> generic(v: T, w: T, k: i32) -> T {
    assert k < 3, ({
        if k > 5 { return v }
        "low".copy()
    })
    return w
}

fn broken() -> i32 {
    var i = 0
    while true {
        assert i < 3, ({
            if i > 2 { break }
            "low".copy()
        })
        i += 1
    }

    return i
}

fn skipped() -> i32 {
    var sum = 0
    for var i = 0; i < 6; ++i {
        assert i < 3, ({
            if i > 2 { continue }
            "low".copy()
        })
        sum += i
    }

    return sum
}

fn yielded(k: i32) -> yield i32 {
    yield 1
    assert k < 3, ({
        yield 5
        if k > 5 { return }
        "low".copy()
    })
    yield 2
}

class Counter {
    var n: i32 = 0

    fn step(self, k: i32) -> i32 {
        assert k < 3, ({
            self.n += 1
            if k > 5 { return self.n }
            "low".copy()
        })
        return 0
    }
}

fn main() -> i32 {
    println(f"returned {returned(1)}")
    println(f"returned {returned(60)}")
    println(f"caught {caught(2)}")
    println(f"caught {caught(60)}")
    println(f"generic {generic(8, 9, 1)} {generic(8, 9, 60)}")
    println(f"broken {broken()}")
    println(f"skipped {skipped()}")
    for x in yielded(1) { println(f"low {x}") }
    for x in yielded(60) { println(f"high {x}") }
    var c = Counter()
    println(f"step {c.step(1)} {c.step(60)} {c.step(60)}")
    var f = fn (k: i32) -> i32 {
        assert k < 3, ({
            if k > 5 { return 7 }
            "low".copy()
        })
        return 1
    }
    println(f"closure {f(1)} {f(60)}")
    return 0
}

// OUT:      end 1
// OUT-NEXT: returned 1
// OUT-NEXT: end 60
// OUT-NEXT: returned 61
// OUT-NEXT: end 2
// OUT-NEXT: caught 1
// OUT-NEXT: end 60
// OUT-NEXT: caught 60
// OUT-NEXT: generic 9 8
// OUT-NEXT: broken 3
// OUT-NEXT: skipped 3
// OUT-NEXT: low 1
// OUT-NEXT: low 2
// OUT-NEXT: high 1
// OUT-NEXT: high 5
// OUT-NEXT: step 0 1 2
// OUT-NEXT: closure 1 7

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
