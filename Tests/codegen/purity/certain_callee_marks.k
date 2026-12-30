// A callee's verdict counts when it is certain that its body runs. A
// specialization in any file may replace the body of a generic function or of a
// member of a generic type, and a virtual function may be overridden: such a
// function keeps its promise and gets no mark, nor does one that calls it. A
// function that is not generic, and calls none, has its mark.

ffi "c++" import "inputs/virtual_effects.hh"

@pure
fn <T> alone(const p: T) -> i32 {
    return 1
}

@pure
fn <T> calls_alone(const p: T) -> i32 {
    return alone(p)
}

@pure
fn calls_instance(x: i32) -> i32 {
    return alone(x)
}

@pure
fn calls_open(x: i32) -> i32 {
    return calls_alone(x)
}

class <T> Held {
    pub var v: i32 = 0

    @pure
    pub fn get(const self) -> i32 {
        return self.v
    }

    @pure
    pub static fn seven() -> i32 {
        return 7
    }
}

@pure
fn plain(x: i32) -> i32 {
    return x + 1
}

@pure
fn of_virtual(s: *const Shape) -> i32 {
    return s->area()
}

fn main() -> i32 {
    var a: Square
    var h         = Held<i32>()
    plain(1)
    calls_instance(1)
    calls_open(1)
    of_virtual(&a)
    h.get()
    Held<i32>::seven()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: __attribute{{(__)?}}((pure)) signed int plain(
// RUN: { %kairo %s -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=NEG
// NEG-NOT: (({{const|pure}})) signed int {{.*}}{{alone|calls_alone|calls_instance|calls_open|of_virtual|get|seven}}(
// NEG: signed int main(
