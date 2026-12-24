// A record literal in a generic body, where a specialization that serves some
// instances leaves a field without a value. A temporary its field points into
// lives to the end of the statement, for the instances of the primary and for
// those of the specialization.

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

var trace: string = ""

fn say(const s: string) {
    trace.push_string(s)
    trace.push_string(" ")
}

fn end(const tag: string, v: i32) {
    println(f"{tag}: {v} {trace}")
    trace.clear()
}

fn view(const d: D) -> [const i32;] {
    return d.b
}

fn head(s: [const i32;], k: i32) -> i32 {
    say(f"h{k}")
    return s[0]
}

struct <T> Rec {
    var v: [const i32;]
    var p: T
}

struct <T> Rec<*T> {
    var v: [const i32;]
    var p: *T
}

fn <T> field(q: T) -> i32 {
    return head(Rec<T> { v: view(D(1)), p: q }.v, 2)
}

fn <T> read(r: Rec<T>) -> i32 {
    say("r")
    return r.v[0]
}

fn <T> passed(q: T) -> i32 {
    return read<T>(Rec<T> { v: view(D(3)), p: q })
}

fn <T> arm(q: T, on: bool) -> i32 {
    return if on => read<T>(Rec<T> { v: view(D(5)), p: q }) else => 0
}

fn main() -> i32 {
    var x = 0
    end("field primary", field(3))
    end("field special", field(&x))
    end("passed primary", passed(5))
    end("passed special", passed(&x))
    end("arm primary", arm(5, true))
    end("arm special", arm(&x, true))
    end("arm not taken", arm(&x, false))
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O0 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: field primary: 1 h2 ~1
// CHECK-NEXT: field special: 1 h2 ~1
// CHECK-NEXT: passed primary: 3 r ~3
// CHECK-NEXT: passed special: 3 r ~3
// CHECK-NEXT: arm primary: 5 r ~5
// CHECK-NEXT: arm special: 5 r ~5
// CHECK-NEXT: arm not taken: 0
