// A record that leaves a field to be set later builds its fields through a
// constructor that takes each value as a closure. A nullable that such a value
// points into belongs to the statement, not to the closure.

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

fn view(const d: D) -> [const i32;] {
    return d.b
}

struct Rec {
    var v: [const i32;]
    var d: D?
    var p: *i32
}

var none: [i32; 2] = [40, 2]

fn made(k: i32) -> D? {
    return D(k)
}

fn view_of(const d: D?) -> [const i32;] {
    if d != null {
        return d.b
    }

    return none
}

fn first(const r: Rec) -> i32 {
    return r.v[0]
}

fn main() -> i32 {
    var x = first(Rec { v: view_of(made(1)), d: made(9), p: &none[0] })
    end("nullable", x)
    x = first(Rec { v: view(D(1)), d: made(9), p: &none[0] })
    end("class", x)
    return 0
}

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK:      nullable: 1 ~9 ~1
// CHECK-NEXT: class: 1 ~9 ~1
