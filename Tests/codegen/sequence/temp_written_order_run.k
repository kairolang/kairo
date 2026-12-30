// Braces whose fields are written out of declared order build the record field
// by field, in the order written, in storage of its own. The record lives to
// the end of the statement, as one built whole does, and so does a second one
// beside it: the last made ends first.

import std::io::println

class Pin {
    var a: [i32; 4]

    fn Pin(self) {
        self.a = [0, 0, 0, 0]
    }

    fn Pin(self, a: i32) {
        self.a = [a, a, a, a]
    }

    @copy fn Pin(self, const other: Self) = delete
    @move fn Pin(self, other: Self) = delete

    fn op finally(self) {
        say(f"~{self.a[1]}")
        self.a[0] = -100
    }
}

struct Late {
    var a: i32
    var m: Pin
}

extend Late {
    fn all(const self) -> [const i32;] {
        return self.m.a
    }

    fn one(const self) -> i32 {
        return self.a
    }
}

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

fn view(const l: Late) -> [const i32;] {
    return l.m.a
}

fn first(const l: Late) -> i32 {
    return l.m.a[0]
}

fn same(s: [const i32;], k: i32) -> [const i32;] {
    return s
}

fn main() -> i32 {
    var x = head(view(Late { m: Pin(n(1)), a: n(2) }), n(3))
    end("argument", x)
    x = head(Late { m: Pin(n(1)), a: n(2) }.all(), n(3))
    end("receiver", x)
    x = head(same(Late { m: Pin(n(1)), a: n(2) }.all(), 0), n(3))
    end("nested receiver", x)
    x = n(7) + head(same(view(Late { m: Pin(n(1)), a: n(2) }), 0), n(3))
    end("second operand", x)
    x = first(Late { m: Pin(n(1)), a: n(2) }) + first(
        Late { m: Pin(n(3)), a: n(4) },
    )

    end("two", x)
    x = first(Late { m: Pin(n(1)), a: n(2) }) + 8 / n(4)
    end("beside a division", x)
    x = Late { m: Pin(n(1)), a: n(2) }.one() + n(3)
    end("a number", x)
    x = Late { m: Pin(n(1)), a: n(2) }.all()[n(3) as usize]
    end("subscript", x)
    for v in same(view(Late { a: 1, m: Pin(n(1)) }), n(3)) {
        x = v
    }

    end("for", x)
    return 0
}

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK:      argument: 1 n1 n2 n3 ~1
// CHECK-NEXT: receiver: 1 n1 n2 n3 ~1
// CHECK-NEXT: nested receiver: 1 n1 n2 n3 ~1
// CHECK-NEXT: second operand: 8 n7 n1 n2 n3 ~1
// CHECK-NEXT: two: 4 n1 n2 n3 n4 ~3 ~1
// CHECK-NEXT: beside a division: 3 n1 n2 n4 ~1
// CHECK-NEXT: a number: 5 n1 n2 n3 ~1
// CHECK-NEXT: subscript: 1 n1 n2 n3 ~1
// CHECK-NEXT: for: 1 n1 n3 ~1
