// A bound under `||` in a `requires` clause is met as the same bound alone is:
// by a member of the type, by the conformance the compiler gives a primitive,
// or by an extension's. Each clause here is the only place of the program that
// asks for its conformance, and it holds by its first operand, by its second
// or by both

import std::io::println

interface Named {
    fn name(const self) -> string
}

interface Twice {
    fn twice(const self) -> i32
}

interface Aged {
    fn age(const self) -> i32
}

interface Never {
    fn never(const self) -> i32
}

class Dog {
    pub fn Dog(self) { }
    pub fn name(const self) -> string { return "dog" }
}

class Cat {
    pub fn Cat(self) { }
    pub fn name(const self) -> string { return "cat" }
    pub fn age(const self) -> i32 { return 9 }
}

extend i64 impl Twice {
    fn twice(const self) -> i32 { return 2 }
}

fn <T> first(const s: T) -> i32 requires T impl ToString || T impl Never { return 1 }

fn <T> second(const s: T) -> i32 requires T impl Never || T impl ToString { return 2 }

fn <T> both(const s: T) -> i32 requires T impl Hash || T impl Ord { return 3 }

fn <T> member(const s: T) -> i32 requires T impl Never || T impl Named { return 4 }

fn <T> members(const s: T) -> i32 requires T impl Aged || T impl Named { return 5 }

fn <T> extended(const s: T) -> i32 requires T impl Never || T impl Twice { return 6 }

fn <T> joined(const s: T) -> i32 requires sizeof T == 8 && (T impl Never || T impl Default) {
    return 7
}

// Beside an overload for one type
fn kind(const s: string) -> i32 { return 8 }

fn <T> kind(const s: T) -> i32 requires T impl Repr || T impl ToString { return 9 }

class <T> Box requires T impl Never || T impl Eq {
    pub var v: T
    pub fn Box(self, v: T) { self.v = v }
    pub fn get(const self) -> i32 requires T impl Never || T impl Copyable { return 10 }
    pub fn <U> with(const self, const u: U) -> i32 requires U impl Never || U impl Hash {
        return 11
    }
}

class <T> Plain {
    pub var v: T
    pub fn Plain(self, v: T) { self.v = v }
}

extend <T> Plain<T> requires T impl Never || T impl Ord {
    fn added(const self) -> i32 { return 12 }
}

// The clause of an extension that gives a conformance: asked for only where the
// conformance is
interface Added {
    fn sum(const self) -> i32
}

extend <T> Plain<T> impl Added requires T impl ToString || T impl Hash {
    fn sum(const self) -> i32 { return 13 }
}

fn <T> summed(const s: T) -> i32 requires T impl Added { return s.sum() }

fn <T> either(const s: T) -> i32 requires T impl Never || T impl Added { return 14 }

// A bound the clause does not need is not asked for: an array of strings has no
// witness of Eq that builds
fn <T> small(const s: T) -> i32 requires sizeof T <= 64 || T impl Eq { return 15 }

fn <T> sized(const s: T) -> i32 requires T impl Eq || sizeof T <= 64 { return 16 }

// A type whose item asks for the conformance the item belongs to
interface Walk {
    type Item impl Twice
    fn kids(const self) -> i32
}

class <T> Kids {
    pub fn Kids(self) { }
}

class <T> Leaves {
    pub fn Leaves(self) { }
}

extend <T> Kids<T> impl Twice requires T impl Named || T impl Walk {
    fn twice(const self) -> i32 { return 1 }
}

extend <T> Leaves<T> impl Twice requires T impl Walk || T impl Never {
    fn twice(const self) -> i32 { return 1 }
}

class Tree {
    pub type Item = Kids<Tree>
    pub fn Tree(self) { }
    pub fn name(const self) -> string { return "tree" }
    pub fn kids(const self) -> i32 { return 17 }
}

class Bush {
    pub type Item = Leaves<Bush>
    pub fn Bush(self) { }
    pub fn kids(const self) -> i32 { return 18 }
}

fn <T> walk(const s: T) -> i32 requires T impl Walk { return s.kids() }

// A member that may panic does not meet a requirement that may not. The other
// bound holds, and the clause is no use of the member
struct Stop {
    var code: i32
}

class Wary {
    pub var n: i32 = 1
    pub fn Wary(self) { }
    pub fn name(const self) -> string { return "wary" }
    pub fn age(const self) panic -> i32 {
        if self.n == 7 {
            panic Stop{code: 1}
        }

        return 1
    }
}

// An item that is an array: the bound on it is the item's own affair
interface Paired {
    type Item impl Eq
    fn pair(const self) -> i32
}

class <T> Pairs {
    pub type Item = [T; 2]
    pub fn Pairs(self) { }
}

extend <T> Pairs<T> impl Paired {
    pub fn pair(const self) -> i32 { return 1 }
}

fn <T> paired(const s: T) -> i32 requires T impl Paired || T impl Never { return 19 }

// Called from a generic body, where only the instance knows the type
fn <T> inner(const s: T) -> i32 requires T impl Hash || sizeof T > 64 { return 21 }

fn <T> through(const s: T) -> i32 { return inner(s) }

fn <T> tested(const s: T) -> i32 {
    eval if T impl Never || T impl Named { return 1 } else { return 0 }
}

fn main() -> i32 {
    println(f"{first(3)} {second("abc")} {both(3u8)}")
    println(f"{member(Dog())} {members(Cat())} {members(Dog())} {extended(4i64)}")
    println(f"{joined(2.5)} {kind("abc")} {kind(3i8)}")
    const b = Box<char>('x')
    println(f"{b.get()} {b.with(true)} {Plain<i16>(3i16).added()}")
    println(f"{through(-1i16)} {tested(Dog())} {tested(3)}")
    println(f"{summed(Plain<u32>(3u32))} {summed(Plain<u64>(3u64))} {either(Plain<u16>(3u16))}")
    const names: [string; 2] = ["a", "b"]
    println(f"{small(names)} {sized(names)} {walk(Tree())} {walk(Bush())}")
    println(f"{paired(Pairs<string>())} {members(Wary())}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: {{^}}1 2 3{{$}}
// CHECK-NEXT: {{^}}4 5 5 6{{$}}
// CHECK-NEXT: {{^}}7 8 9{{$}}
// CHECK-NEXT: {{^}}10 11 12{{$}}
// CHECK-NEXT: {{^}}21 1 0{{$}}
// CHECK-NEXT: {{^}}13 13 14{{$}}
// CHECK-NEXT: {{^}}15 16 17 18{{$}}
// CHECK-NEXT: {{^}}19 5{{$}}
