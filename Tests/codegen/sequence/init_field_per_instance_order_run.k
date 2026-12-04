// An initializer in a duck-typed generic body (`<T: type>`), written out
// of declaration order, whose field values include calls typed only per
// instance (`x.get("a")`). Its fields run in the order written: a typed
// value with an effect is bound ahead and the untyped one is left where
// it stands, which then runs after it; two untyped values written against
// declaration order are built field by field where a local or a borrowed
// temporary holds them.

import std::io::println

class Box {
    pub var v: i32 = 0
    fn get(self, const s: string) -> i32 {
        println(s)
        return self.v
    }
}

fn say(x: i32) -> i32 {
    println(f"say {x}")
    return x
}

struct <T> GI { var a: i32; var n: i32; var t: T }

// Declared a, b; written b, a below.
struct Ab { var a: i32; var b: i32 }

fn sum(const ab: Ab) -> i32 {
    return ab.a + ab.b
}

fn <T: type> mixed(x: T) -> GI<T> {
    return GI<T> { n: say(1), a: x.get("a"), t: x }
}

fn <T: type> local(x: T) -> i32 {
    var ab = Ab { b: x.get("b"), a: x.get("a") }
    return ab.a + ab.b
}

fn <T: type> lent(x: T) -> i32 {
    return sum(Ab { b: x.get("b"), a: x.get("a") })
}

fn main() -> i32 {
    var b = Box()
    b.v = 5
    var g = mixed(b)
    println(f"mixed {g.a + g.n}")
    println(f"local {local(b)}")
    println(f"lent {lent(b)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -fduck-generics -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
//
// OUT:      say 1
// OUT-NEXT: a
// OUT-NEXT: mixed 6
// OUT-NEXT: b
// OUT-NEXT: a
// OUT-NEXT: local 10
// OUT-NEXT: b
// OUT-NEXT: a
// OUT-NEXT: lent 10
