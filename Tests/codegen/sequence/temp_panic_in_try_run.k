// The payload of a `panic` inside a `try` is put into the slot its `catch`
// reads: a temporary the payload is computed from lives until the slot holds
// the error, and ends before the `catch` runs.

import std::io::println

class D {
    var n: i32
    var b: [i32; 4]

    fn D(self, n: i32) {
        self.n = n
        self.b = [n, n, n, n]
    }

    @move fn D(self, other: Self) {
        self.n  = other.n
        self.b  = other.b
        other.n = -other.n
    }

    fn op finally(self) {
        if self.n > 0 {
            say(f"~{self.n}")
        }

        self.b[0] = -100
    }

    fn all(const self) -> [const i32;] {
        return self.b
    }
}

struct Bad { var k: i32 }
struct Other { var k: i32 }

var out: string = ""

fn say(const s: string) {
    out.push_string(s)
    out.push_string(" ")
}

fn n(x: i32) -> i32 {
    say(f"n{x}")
    return x
}

fn end(const tag: string, v: i32) {
    println(f"{tag}: {v} {out}")
    out.clear()
}

fn head(s: [const i32;], k: i32) -> i32 {
    return s[0]
}

fn pass(k: i32) panic(Other) -> i32 {
    if k > 5 {
        panic Other { k: k }
    }

    return k
}

fn <T> generic(q: T, k: i32) -> i32 {
    try {
        panic Bad { k: head(D(k).all(), n(1)) }
    } catch e: Bad {
        say("in")
        return e.k
    }

    return 0
}

fn each(k: i32) panic(Bad) -> yield i32 {
    yield k
    panic Bad { k: head(D(k).all(), n(1)) + n(2) }
}

fn main() -> i32 {
    var x = 0
    try {
        panic Bad { k: head(D(1).all(), n(2)) }
    } catch e: Bad {
        say("in")
        x = e.k
    }

    end("statement", x)
    try {
        say("a")
        if n(1) == 1 {
            panic Bad { k: head(D(3).all(), n(2)) + n(4) }
        }
    } catch e: Bad {
        x = e.k
    }

    end("in an if", x)
    try {
        x = pass(1)
        panic Bad { k: head(D(4).all(), n(2)) / n(1) }
    } catch o: Other {
        x = o.k
    } catch e: Bad {
        x = e.k
    }

    end("two errors", x)
    try {
        try {
            x = pass(6)
        } catch o: Other {
            panic Bad { k: head(D(o.k).all(), n(2)) }
        }
    } catch e: Bad {
        x = e.k
    }

    end("from a catch", x)
    x = 0
    for var i = 1; i < 3; ++i {
        try {
            panic Bad { k: head(D(i).all(), n(5)) }
        } catch e: Bad {
            x = x * 10 + e.k
        }
    }

    end("in a loop", x)
    end("generic", generic("q", 7))
    try {
        for v in each(8) {
            x = v
        }
    } catch e: Bad {
        x = e.k
    }

    end("generator", x)
    return 0
}

// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK:      statement: 1 n2 ~1 in
// CHECK-NEXT: in an if: 7 a n1 n2 n4 ~3
// CHECK-NEXT: two errors: 4 n2 n1 ~4
// CHECK-NEXT: from a catch: 6 n2 ~6
// CHECK-NEXT: in a loop: 12 n5 ~1 n5 ~2
// CHECK-NEXT: generic: 7 n1 ~7 in
// CHECK-NEXT: generator: 10 n1 n2 ~8
