// A body moves only its own locals into a result. Every token of a macro
// expansion has the invocation's range, so a global the expansion made, and a
// local a closure captures, lie in the body's range too and are told apart by
// what they are: neither can be taken out by `??`.

class M {
    var x: i32 = 0
    fn M(self) { }
    @move fn M(self, other: Self) = default
}

fn take(m: M) { }

macro global!() {
    var g: M? = M()
    fn eat() {
        take(g ?? M())
    }
}

macro captured!() {
    fn outer() {
        var held: M? = M()
        var f = fn ()|held| {
            take(held ?? M())
        }
        f()
    }
}

macro local!() {
    fn mine() {
        var own: M? = M()
        take(own ?? M())
    }
}

global!()
captured!()
local!()

fn main() -> i32 {
    eat()
    outer()
    mine()
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: own_local_in_macro.k:[[@LINE-13]]:1: error [SC182E]: cannot copy a value of type 'M'
// CHECK-DAG: own_local_in_macro.k:[[@LINE-13]]:1: error [SC182E]: cannot copy a value of type 'M'
