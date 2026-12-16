// A builtin type meets a panicking operator requirement with its own
// operator: the operator never panics, so the call through the bound
// returns its value as the Ok of the requirement's panic result. Covered
// for a comparison, `<=>`, binary and unary operators and a compound
// assignment.

import std::io::println

struct Bad {
    var at: i32
}

interface Same {
    fn op == (const self, o: Self) panic(Bad) -> bool
}

interface Order {
    fn op <=> (const self, o: Self) panic(Bad) -> Ordering
}

interface Math {
    fn op + (const self, o: Self) panic(Bad) -> Self
    fn op - (const self) panic(Bad) -> Self
}

interface Step {
    fn op += (self, o: Self) panic(Bad)
}

// A class whose operator does panic, through the same bound.
class N impl Same {
    pub var v: i32
    fn N(self, v: i32) {
        self.v = v
    }

    fn op == (const self, o: N) panic(Bad) -> bool {
        if self.v < 0 {
            panic Bad { at: self.v }
        }

        return self.v == o.v
    }
}

fn <T impl Same> same(a: T, b: T) panic(Bad) -> bool {
    return a == b
}

fn <T impl Order> less(a: T, b: T) panic(Bad) -> bool {
    return (a <=> b) == Ordering::Less
}

fn <T impl Math> twice(a: T) panic(Bad) -> T {
    return a + a
}

fn <T impl Math> negated(a: T) panic(Bad) -> T {
    return -a
}

fn <T impl Step> stepped(a: T, b: T) panic(Bad) -> T {
    var s = a
    s += b
    return s
}

fn main() -> i32 {
    var a = try same(3, 3) catch e: Bad => false
    var b = try same(3, 4) catch e: Bad => true
    var c = try same(1.5, 1.5) catch e: Bad => false
    println(f"same {a} {b} {c}")
    var d = try same(N(2), N(2)) catch e: Bad => false
    var f = try same(N(-2), N(-2)) catch e: Bad => e.at == -2
    println(f"class {d} {f}")
    var g = try less(4, 5) catch e: Bad => false
    var h = try less(5, 4) catch e: Bad => true
    println(f"less {g} {h}")
    var i = try twice(21) catch e: Bad => 0
    var j = try negated(7) catch e: Bad => 0
    var k = try stepped(40, 2) catch e: Bad => 0
    println(f"math {i} {j} {k}")
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: same true false true
// CHECK-NEXT: class true true
// CHECK-NEXT: less true false
// CHECK-NEXT: math 42 -7 42
