// A mixin base is part of the class it is made for: where a `*K<X>` is cast to
// `*X`, every object with a `K<Q>` has to be a Q. A class that derives
// `K<Q>` and is no Q is an error at the class. A `K<Q>` held by value outside
// a Q is an error where it is held: a variable, a field, a parameter, a
// result, a temporary, an element, a copy. crtp_object_part_run.k is the
// working side, crtp_object_no_cast.k a mixin that casts nothing.

class <X derives K<X>> K {
    pub var h: i32 = 3
    pub fn me(self) -> *X {
        return &self as *X
    }
}

class <X derives Mid<X>> Mid derives K<X> { pub var m: i32 = 4 }

class Q derives K<Q> { pub var q: i32 = 11 }

class R derives Mid<R> { pub var r: i32 = 12 }

// Another class's base, directly and through the chain.
class W derives K<Q> { }
class V derives Mid<R> { }

// A class between the mixin and S: right inside an S, wrong by itself.
class Between derives K<S> { }
class S derives Between { pub var s: i32 = 13 }

class Holds { pub var k: K<Q> }

fn takes(k: K<Q>) -> i32 {
    return k.h
}

fn gives(p: *K<Q>) -> K<Q> {
    return *p
}

fn main() {
    var plain           = K<Q>()
    var chain           = Mid<R>()
    var alone           = Between()
    var q               = Q()
    var copy            = *(&q as *K<Q>)
    var many: [K<Q>; 2]
    var h               = K<Q>().h
    var *heap           = @create K<Q>()
}

// --- lit wiring -----------------------------------------------------------

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: :22:7: error [SC001E]: class 'W' derives a 'K<Q>' that no 'Q' contains
// CHECK-DAG: :11:16: note [I900N]: '*K<X>' is cast to '*X' here, which takes every 'K<Q>' for part of a 'Q'
// CHECK-DAG: :23:7: error [SC001E]: class 'V' derives a 'K<R>' that no 'R' contains
// CHECK-DAG: :29:23: error [SC001E]: field 'k' holds a 'K<Q>' by value, and no 'Q' contains this 'K<Q>'
// CHECK-DAG: :31:10: error [SC001E]: parameter 'k' takes a 'K<Q>' by value, and no 'Q' contains this 'K<Q>'
// CHECK-DAG: :35:23: error [SC001E]: function 'gives' returns a 'K<Q>' by value, and no 'Q' contains this 'K<Q>'
// CHECK-DAG: :40:9: error [SC001E]: variable 'plain' holds a 'K<Q>' by value, and no 'Q' contains this 'K<Q>'
// CHECK-DAG: :41:9: error [SC001E]: variable 'chain' holds a 'Mid<R>' by value, and no 'R' contains this 'K<R>'
// CHECK-DAG: :42:9: error [SC001E]: variable 'alone' holds a 'Between' by value, and no 'S' contains this 'K<S>'
// CHECK-DAG: :44:9: error [SC001E]: variable 'copy' holds a 'K<Q>' by value, and no 'Q' contains this 'K<Q>'
// CHECK-DAG: :45:9: error [SC001E]: variable 'many' holds a '[K<Q>; 2]' by value, and no 'Q' contains this 'K<Q>'
// CHECK-DAG: :46:27: error [SC001E]: this expression makes a 'K<Q>', and no 'Q' contains this 'K<Q>'
// CHECK-DAG: :47:35: error [SC001E]: this expression makes a 'K<Q>', and no 'Q' contains this 'K<Q>'
