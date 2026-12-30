// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s

// One true operand of the '||' in an extension's clause makes the conformance
// hold, and it fails where none is true: for a bound and an 'eval if' alike

import std::io::println

interface Shape {
    fn area(const self) -> i32
}

interface Named {
    fn name(const self) -> i32
}

interface Loud {
    fn loud(const self) -> i32
}

class Square {
    pub fn Square(self) { }
    pub fn area(const self) -> i32 {
        return 1
    }
}

class Label {
    pub fn Label(self) { }
    pub fn name(const self) -> i32 {
        return 2
    }
}

class Plain {
    pub fn Plain(self) { }
}

class <T> Either {
    pub fn Either(self, const v: T) { }
}

class <T> Sized {
    pub fn Sized(self, const v: T) { }
}

class <T> Same {
    pub fn Same(self, const v: T) { }
}

extend <T> Either<T> impl Loud requires T impl Shape || T impl Named {
    pub fn loud(const self) -> i32 {
        return 5
    }
}

extend <T> Sized<T> impl Loud requires T impl Shape || sizeof T > 2 {
    pub fn loud(const self) -> i32 {
        return 6
    }
}

extend <T> Same<T> impl Loud requires T impl Shape || T == i32 {
    pub fn loud(const self) -> i32 {
        return 7
    }
}

fn <T impl Loud> shout(const t: T) -> i32 {
    return t.loud()
}

fn <T> maybe(const t: T) -> i32 {
    eval if T impl Loud {
        return t.loud()
    } else {
        return 0
    }
}

fn main() -> i32 {
    // CHECK: 5 5 5 0 0
    println(
        f"{shout(Either(Square()))} {shout(Either(Label()))} {maybe(Either(Label()))} {maybe(Either(Plain()))} {maybe(Either(4))}",
    )

    // CHECK-NEXT: 6 6 6 0
    println(
        f"{shout(Sized(Square()))} {shout(Sized(4))} {maybe(Sized(4))} {maybe(Sized(4 as u8))}",
    )

    // CHECK-NEXT: 7 7 7 0 0
    println(
        f"{shout(Same(Square()))} {shout(Same(4))} {maybe(Same(4))} {maybe(Same(4 as u8))} {maybe(Same(Label()))}",
    )

    return 0
}
