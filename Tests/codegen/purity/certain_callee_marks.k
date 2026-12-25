// A callee's verdict counts when it is certain that its body runs. In a
// generic body no operation with a type that depends on its parameters is
// certain, and a virtual function may be overridden: the function around it
// keeps its promise and gets no mark, nor does one that calls it. A generic
// function whose body has no such operation keeps its mark, and so does a
// call of it from a function that is not generic.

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
fn of_virtual(s: *const Shape) -> i32 {
    return s->area()
}

fn main() -> i32 {
    var a: Square
    var h         = Held<i32>()
    calls_instance(1)
    calls_open(1)
    of_virtual(&a)
    h.get()
    Held<i32>::seven()
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: __attribute{{(__)?}}((pure)) signed int alone(
// CHECK-DAG: __attribute{{(__)?}}((pure)) signed int calls_instance(
// CHECK-DAG: __attribute{{(__)?}}((pure)) signed int seven(
// RUN: { %kairo %s -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=NEG
// NEG-NOT: (({{const|pure}})) signed int {{.*}}{{calls_alone|calls_open|of_virtual|get}}(
// NEG: signed int main(
