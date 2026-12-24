// `x += v` where `x` names a global, or a lane vector whose shift masks its
// count, is written through a name bound to `x`. What `v` makes still lives to
// the end of the statement, as it does where `x` is a local number.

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
}

var out: string = ""

fn say(const s: string) {
    out.push_string(s)
    out.push_string(" ")
}

fn end(const tag: string, v: i32) {
    println(f"{tag}: {v} {out}")
    out.clear()
}

fn num(const d: D) -> i32 {
    return d.b[0]
}

var total: i32 = 1

fn show(v: i32) -> i32 {
    say("show")
    return v
}

fn lane(v: __builtin_i32x4) -> i32 {
    say("show")
    return v[0]
}

fn main() -> i32 {
    var x = show(total += num(D(1)))
    end("global", x)

    var l = 1
    x = show(l += num(D(1)))
    end("local", x)
    static s: i32 = 1
    x = show(s += num(D(1)))
    end("static", x)

    var v: __builtin_i32x4 = [1, 2, 3, 4]
    x = lane(v <<= num(D(1)))
    end("lane shift", x)
    return 0
}

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK:      global: 2 show ~1
// CHECK-NEXT: local: 2 show ~1
// CHECK-NEXT: static: 2 show ~1
// CHECK-NEXT: lane shift: 2 show ~1
