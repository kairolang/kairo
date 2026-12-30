// Braces whose head is written without its arguments type each value for the field it
// fills, as under a head with all of them: a number that needs the `i64` of its
// field is worked out in `i64`, in a generic body and outside one.

import std::io::println

fn <T> same(t: T) -> T {
    return t
}

struct <T> Pick { var v: T; var k: i32 }
struct <T> Pick<*T> { var v: *T; var k: i64 }
struct <T> Whole { var v: T; var k: i64 }
struct <T> Ahead { var k: i64; var v: T }
struct <T> Row { var v: T; var k: [i64; 2] }
struct <T> Both { var v: T; var k: (i64, i32) }
struct <T> Maybe { var v: T; var k: i64? }
struct <T> Outer { var v: T; var g: Whole<T> }
struct <T> Half { var v: T; var k: f64 }
struct <A, B> Two { var a: A; var b: B }
type <T> Ptr = Pick<*T>

class <T> Num {
    pub var v: T

    pub fn get(const self) -> T {
        return self.v
    }
}

class <T> Made {
    pub var v: T

    pub fn Made(self, t: T) {
        self.v = t
    }

    pub fn get(const self) -> T {
        return self.v
    }
}

fn <T> generic(t: T, n: i32) {
    var y: i32 = 3
    var plain_w = Pick { v: &y, k: same(3) + (if n > 3 => 2147483647 else => 1) }
    println(f"generic plain {plain_w.k}")
    var one_w = Whole { v: 1, k: same(3) + (if n > 3 => 2147483647 else => 1) }
    println(f"generic one {one_w.k}")
    var first_w = Ahead { k: same(3) + (if n > 3 => 2147483647 else => 1), v: 1 }
    println(f"generic first {first_w.k}")
    var operator_w = Whole { v: 1, k: 2000000000 + (if n > 3 => 2000000000 else => 1) }
    println(f"generic operator {operator_w.k}")
    var added_w = Whole { v: 1, k: n + same(3) + (if n > 3 => 2147483647 else => 1) }
    println(f"generic added {added_w.k}")
    var arms_w = Whole {
        v: 1,
        k: if n > 3 => same(3) + (if n > 3 => 2147483647 else => 1) else => n,
    }

    println(f"generic arms {arms_w.k}")
    var list_w = Row { v: 1, k: [same(3) + (if n > 3 => 2147483647 else => 1), 2] }
    println(f"generic list {list_w.k[0]}")
    var tuple_w = Both { v: 1, k: (same(3) + (if n > 3 => 2147483647 else => 1), 2) }
    println(f"generic tuple {tuple_w.k.0}")
    var nullable_w = Maybe { v: 1, k: same(3) + (if n > 3 => 2147483647 else => 1) }
    println(f"generic nullable {unwrap!(nullable_w.k)}")
    var nested_w = Outer {
        v: 1,
        g: Whole { v: 1, k: same(3) + (if n > 3 => 2147483647 else => 1) },
    }

    println(f"generic nested {nested_w.g.k}")
    var braces_w = Whole { v: 1, k: Num { v: 3 }.get() + (if n > 3 => 2147483647 else => 1) }
    println(f"generic braces {braces_w.k}")
    var constructor_w = Whole { v: 1, k: Made(3).get() + (if n > 3 => 2147483647 else => 1) }
    println(f"generic constructor {constructor_w.k}")
    var short_w = Two<i64> { a: same(3) + (if n > 3 => 2147483647 else => 1), b: 2.5 }
    println(f"generic short {short_w.a}")
    var alias_w = Ptr { v: &y, k: same(3) + (if n > 3 => 2147483647 else => 1) }
    println(f"generic alias {alias_w.k}")
    var half_w = Half { v: 1, k: same(7) / 2 }
    println(f"generic half {half_w.k}")
}

fn main() -> i32 {
    var n      = 5
    var y: i32 = 3
    var plain_w = Pick { v: &y, k: same(3) + (if n > 3 => 2147483647 else => 1) }
    println(f"plain {plain_w.k}")
    var one_w = Whole { v: 1, k: same(3) + (if n > 3 => 2147483647 else => 1) }
    println(f"one {one_w.k}")
    var first_w = Ahead { k: same(3) + (if n > 3 => 2147483647 else => 1), v: 1 }
    println(f"first {first_w.k}")
    var operator_w = Whole { v: 1, k: 2000000000 + (if n > 3 => 2000000000 else => 1) }
    println(f"operator {operator_w.k}")
    var added_w = Whole { v: 1, k: n + same(3) + (if n > 3 => 2147483647 else => 1) }
    println(f"added {added_w.k}")
    var arms_w = Whole {
        v: 1,
        k: if n > 3 => same(3) + (if n > 3 => 2147483647 else => 1) else => n,
    }

    println(f"arms {arms_w.k}")
    var list_w = Row { v: 1, k: [same(3) + (if n > 3 => 2147483647 else => 1), 2] }
    println(f"list {list_w.k[0]}")
    var tuple_w = Both { v: 1, k: (same(3) + (if n > 3 => 2147483647 else => 1), 2) }
    println(f"tuple {tuple_w.k.0}")
    var nullable_w = Maybe { v: 1, k: same(3) + (if n > 3 => 2147483647 else => 1) }
    println(f"nullable {unwrap!(nullable_w.k)}")
    var nested_w = Outer {
        v: 1,
        g: Whole { v: 1, k: same(3) + (if n > 3 => 2147483647 else => 1) },
    }

    println(f"nested {nested_w.g.k}")
    var braces_w = Whole { v: 1, k: Num { v: 3 }.get() + (if n > 3 => 2147483647 else => 1) }
    println(f"braces {braces_w.k}")
    var constructor_w = Whole { v: 1, k: Made(3).get() + (if n > 3 => 2147483647 else => 1) }
    println(f"constructor {constructor_w.k}")
    var short_w = Two<i64> { a: same(3) + (if n > 3 => 2147483647 else => 1), b: 2.5 }
    println(f"short {short_w.a}")
    var alias_w = Ptr { v: &y, k: same(3) + (if n > 3 => 2147483647 else => 1) }
    println(f"alias {alias_w.k}")
    var half_w = Half { v: 1, k: same(7) / 2 }
    println(f"half {half_w.k}")
    generic(1, n)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      plain 2147483650
// OUT-NEXT: one 2147483650
// OUT-NEXT: first 2147483650
// OUT-NEXT: operator 4000000000
// OUT-NEXT: added 2147483655
// OUT-NEXT: arms 2147483650
// OUT-NEXT: list 2147483650
// OUT-NEXT: tuple 2147483650
// OUT-NEXT: nullable 2147483650
// OUT-NEXT: nested 2147483650
// OUT-NEXT: braces 2147483650
// OUT-NEXT: constructor 2147483650
// OUT-NEXT: short 2147483650
// OUT-NEXT: alias 2147483650
// OUT-NEXT: half 3.5
// OUT-NEXT: generic plain 2147483650
// OUT-NEXT: generic one 2147483650
// OUT-NEXT: generic first 2147483650
// OUT-NEXT: generic operator 4000000000
// OUT-NEXT: generic added 2147483655
// OUT-NEXT: generic arms 2147483650
// OUT-NEXT: generic list 2147483650
// OUT-NEXT: generic tuple 2147483650
// OUT-NEXT: generic nullable 2147483650
// OUT-NEXT: generic nested 2147483650
// OUT-NEXT: generic braces 2147483650
// OUT-NEXT: generic constructor 2147483650
// OUT-NEXT: generic short 2147483650
// OUT-NEXT: generic alias 2147483650
// OUT-NEXT: generic half 3.5
