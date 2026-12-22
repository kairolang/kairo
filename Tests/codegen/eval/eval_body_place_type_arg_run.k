// A constant runs a compile-time body that the source reaches only through a
// type argument, a bounded generic, or a generic called from a generic, so that
// body is written above the constant. Each body also names a constant further
// down on a path it does not take.

import std::io

eval fn pick(n: i32) -> i32 {
    if n == 0 {
        return 7
    }

    return n + LATE
}

// A static method of a type argument.
interface Named {
    static eval fn base() -> i32
}

class Fixed impl Named {
    pub var v: i32 = 0

    static eval fn base() -> i32 {
        eval X = pick(0)
        return X
    }
}

eval fn <T impl Named> of_type() -> i32 {
    return T::base()
}

// A method of a value built from the type argument.
interface Num {
    eval fn Num(self)
    eval fn num(const self) -> i32
}

class Built impl Num {
    pub var v: i32

    eval fn Built(self) {
        self.v = 1
    }

    eval fn num(const self) -> i32 {
        eval X = pick(0)
        return X
    }
}

eval fn <T impl Num> of_built() -> i32 {
    var t = T()
    return t.num()
}

// A generic reached only from another generic.
eval(maybe) fn <T> inner(x: T) -> i32 {
    return pick(0)
}

eval(maybe) fn <T> outer(x: T) -> i32 {
    return inner(x)
}

eval(maybe) fn nested() -> i32 {
    return outer(1)
}

eval STATIC = of_type<Fixed>()
eval MADE   = of_built<Built>()
eval NESTED = nested()
eval LATE   = 5

fn main() -> i32 {
    io::println(f"{STATIC} {MADE} {NESTED} {LATE}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: 7 7 7 5
