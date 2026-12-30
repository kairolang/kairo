// A value predicate in an extension's `requires` clause is decided for the
// receiver's type. A member of the block does not exist where it is false:
// a use that has nothing else gives one error, which names the false part.

import self::inputs::ext_value_clause_lib::*

struct <T> Box {
    var v: T
}

// CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: note [SC153N]: this is false for 'Box<i32>'
extend <T> Box<T> requires sizeof T > 100 {
    pub fn wide(const self) -> i32 {
        return 1
    }

    pub fn <U> pick(const self, u: U) -> i32 {
        return 2
    }

    pub static fn make() -> i32 {
        return 3
    }

    pub fn op + (const self, o: Box<T>) -> i32 {
        return 4
    }
}

// CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: note [SC153N]: this is false for 'Box<i32>'
extend <T> Box<T> requires __builtin_is_same<T, u8>() {
    pub fn octet(const self) -> i32 {
        return 5
    }
}

// CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: note [SC153N]: this is false for 'Box<i32>'
extend <T> Box<T> requires false {
    pub fn never(const self) -> i32 {
        return 6
    }
}

struct <T> Own {
    var v: T
}

extend <T> Own<T> {
    pub fn wide(const self) -> i32 requires sizeof T > 100 {
        return 7
    }
}

class <T> Base {
    pub var v: T
}

// CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: note [SC153N]: this is false for 'Derived<i32>'
extend <T> Base<T> requires sizeof T > 100 {
    pub fn based(const self) -> i32 {
        return 8
    }
}

class <T> Derived derives Base<T> { }

// CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: note [SC153N]: this is false for 'i32'
extend i32 requires false {
    pub fn odd(const self) -> i32 {
        return 9
    }
}

extend <T> [const T;] requires __builtin_is_same<T, u8>() {
    pub fn text(const self) -> i32 {
        return 10
    }
}

extend <T> [T] requires sizeof T > 100 {
    pub fn huge(const self) -> i32 {
        return 11
    }
}

struct <T> Str {
    var v: T
}

extend <T> Str<T> requires sizeof T > 100 {
    pub fn op as (const self) -> string {
        return "s"
    }
}

struct <T> Num {
    var v: T
}

extend <T> Num<T> requires sizeof T > 100 {
    @implicit pub fn op as (const self) -> i64 {
        return 1
    }
}

interface Named {
    fn name(const self) -> i32
}

struct <T> Tag {
    var v: T
}

extend <T> Tag<T> impl Named requires sizeof T > 100 {
    pub fn name(const self) -> i32 {
        return 12
    }
}

fn <T impl Named> named(x: T) -> i32 {
    return x.name()
}

fn <T impl ToString> show(x: T) -> string {
    return x as string
}

fn <T> later(b: Box<T>) -> i32 {
    return b.octet()
}

fn main() -> i32 {
    var b = Box<i32> { v: 1 }
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC153E]: 'wide' cannot be called on 'Box<i32>'
    var n = b.wide()
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC153E]: 'pick' cannot be called on 'Box<i32>'
    n += b.pick(1)
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC153E]: 'pick' cannot be called on 'Box<i32>'
    n += b.pick<i64>(1)
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [{{SC153E|SC300E}}]:
    n += Box<i32>::make()
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC300E]:
    n += b + b
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC153E]: 'octet' cannot be called on 'Box<i32>'
    n += b.octet()
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC153E]: 'never' cannot be called on 'Box<i32>'
    n += b.never()
    var o = Own<i32> { v: 1 }
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC153E]: 'wide' cannot be called on 'Own<i32>'
    n += o.wide()
    var d = Derived<i32>{}
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC153E]: 'based' cannot be called on 'Derived<i32>'
    n += d.based()
    var i: i32 = 1
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC153E]: 'odd' cannot be called on 'i32'
    n += i.odd()
    var l: [i32]        = [1]
    var s: [const i32;] = l
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC153E]: 'text' cannot be called on
    n += s.text()
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC153E]: 'huge' cannot be called on
    n += l.huge()
    var t = Str<i32> { v: 1 }
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC153E]:
    var u = t as string
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC162E]:
    var w = show(t)
    var g = Tag<i32> { v: 1 }
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC162E]:
    n += named(g)
    var f = Far<i32> { v: 1 }
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC153E]: 'far' cannot be called on 'Far<i32>'
    n += f.far()
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC300E]:
    n += later(Box<i64> { v: 1 })
    var k = Num<i32> { v: 1 }
    // CHECK-DAG: :[[@LINE+1]]:{{[0-9]+}}: error [SC028E]: cannot convert 'Num<i32>' to 'i64'
    var q: i64 = k
    return n
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
