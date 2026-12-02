// A type that a module re-exports with `pub import` is named by a
// qualified path in a type exactly as in an expression: as a parameter,
// a local, a field, a return type, a generic argument and a cast target,
// through a wildcard re-export, a selective one and a module re-exported by
// name.

// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --allow-empty
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 42

// CHECK-NOT: error

import mid
import mid_named

class Holder {
    pub var b: mid::Box
}

fn take(b: mid::Box, n: mid::Num) -> mid::Num {
    return b.v + n
}

fn named(b: mid_named::Box) -> i32 {
    return b.v
}

fn deep(d: mid::nested::Deep, b: mid::nested::Box) -> i32 {
    return d.v + b.v
}

fn first(xs: [mid::Box]) -> mid::Box {
    return xs[0]
}

class <T> W {
    pub var x: T
}

fn <T> id(x: T) -> T {
    return x
}

fn main() -> i32 {
    var b:  mid::Box   = mid::make(10)
    var n              = 7 as mid::Num
    var h              = Holder { b: mid::make(5) }
    var xs: [mid::Box] = [mid::make(3)]
    var o:  mid::Own   = mid::Own{}
    var d              = mid::nested::Deep{}
    d.v = 1
    var nb: mid::nested::Box = mid::make(2)
    var sb: mid_named::Box   = mid::make(4)
    var w                    = W<mid::Box> { x: mid::make(6) }
    var m                    = id<mid::Num>(4)
    return take(b, n) + h.b.v + first(xs).v + o.v + deep(d, nb) + named(sb) + w.x.v + m
}
