// RUN: rm -f %t.exe
// RUN: %kairo %s -A SC060W -A SC224W -o %t.exe
// RUN: %t.exe | %FileCheck %s
//
// A `_` parameter is a discard (variables.mdx, Discards): it binds no name,
// so a signature may hold any number of them, and a body `var _` beside one
// is no redefinition either. The argument is still passed: arity, defaults,
// a witness forward, a constructor, an extension member, a closure and a
// by-value parameter's destruction all behave as with named parameters.

import std::io::println

class Guard {
    var id: i32
    fn Guard(self, i: i32) { self.id = i }
    fn op finally(self) { println(f"drop {self.id}") }
}

interface Pick {
    fn pick(self, _: i32, _: i32) -> i32
}

class Box impl Pick {
    var v: i32
    fn Box(self, _: i32, v: i32, _: i32) { self.v = v }
    fn pick(self, _: i32, _: i32) -> i32 { return self.v }
    fn third(self, _: i32, _: i32, _: i32) -> i32 { return self.v + 3 }
}

class Num { var n: i32 = 7 }

extend Num {
    fn ext(self, _: i32, _: i32) -> i32 { return self.n }
}

fn two(_: i32, _: i32) -> i32 { return 2 }
fn three(_: i32, _: string, _: f64) -> i32 { return 3 }
fn defaults(_: i32 = 10, _: i32 = 20) -> i32 { return 4 }
fn <T> gen(_: T, _: T) -> i32 { return 5 }
fn <T impl Pick> through(t: T) -> i32 { return t.pick(1, 2) }
fn drops(_: Guard, _: Guard) { println("in drops") }

fn shadow(_: i32) -> i32 {
    var _ = 5
    var _ = 6
    return 6
}

fn apply(f: fn(i32, i32) -> i32) -> i32 { return f(1, 2) }

fn main() -> i32 {
    println(f"two {two(1, 2)}")
    var t3 = three(1, "x", 2.0)
    println(f"three {t3}")
    println(f"defaults {defaults()} {defaults(1)} {defaults(1, 2)}")
    var gs = gen("a", "b")
    println(f"gen {gen(1, 2)} {gs}")
    var b = Box(1, 8, 2)
    println(f"method {b.pick(1, 2)} {b.third(1, 2, 3)}")
    println(f"witness {through(b)}")
    var n = Num()
    println(f"ext {n.ext(1, 2)}")
    println(f"shadow {shadow(1)}")
    var c = apply(fn (_: i32, _: i32) -> i32 { return 9 })
    println(f"closure {c}")
    drops(Guard(1), Guard(2))
    println("end")
    return 0
}

// CHECK:      two 2
// CHECK-NEXT: three 3
// CHECK-NEXT: defaults 4 4 4
// CHECK-NEXT: gen 5 5
// CHECK-NEXT: method 8 11
// CHECK-NEXT: witness 8
// CHECK-NEXT: ext 7
// CHECK-NEXT: shadow 6
// CHECK-NEXT: closure 9
// CHECK-NEXT: in drops
// CHECK-NEXT: drop 2
// CHECK-NEXT: drop 1
// CHECK-NEXT: end
