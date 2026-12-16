struct P {
    pub var x: i32
    pub var y: i32
    eval fn P(self, x: i32, y: i32) {
        self.x = x
        self.y = y
    }
}

struct Plain {
    pub var x: i32
    pub var y: i32
}

struct Box {
    pub var p: P = P(0, 0)
}

class <eval V: P> G { }
class <eval V: Plain> H { }
class <eval V: Box> K { }

eval ORIGIN: P = P(0, 0)

fn main() -> i32 {
    var a = G<P(1, 2)>()
    var b = G<ORIGIN>()
    var c = H<Plain { x: 1, y: 2 }>()
    var d = K<Box { p: P(1, 2) }>()
    var e = G<P { x: 1, y: 2 }>()
    var f = K<Box { p: P { x: 1, y: 2 } }>()
    e = a
    d = f
    b = G<P { x: 0, y: 0 }>()
    return 0
}

// Two arguments with the same value are the same type (generics.mdx, Value
// parameters): a struct with an `eval` constructor is written by a call of it
// or by its fields, in an argument and in a part of one.
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error ["
