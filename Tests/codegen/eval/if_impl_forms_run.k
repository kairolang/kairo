// `eval if T impl I` gives the answer a bound and a `requires` clause give
// (if_impl_forms_reject.k). A member that is not `pub`, by its
// word or by none, implements an interface only for an `impl` its own file
// declares, whichever file asks. The columns are: fits, mutable `self`,
// `priv`, no word, another return type, a parameter more, `static`, no member,
// and `priv` and no word on a class that declares the `impl`.

import self::inputs::if_impl_forms_lib::*
import self::inputs::if_impl_module::shapes::*
import std

pub class NearFits {
    pub fn area(const self) -> i32 {
        return 7
    }

    pub fn NearFits(self) { }
}

pub class NearMut {
    pub fn area(self) -> i32 {
        return 7
    }

    pub fn NearMut(self) { }
}

pub class NearPriv {
    priv fn area(const self) -> i32 {
        return 7
    }

    pub fn NearPriv(self) { }
}

pub class NearPlain {
    fn area(const self) -> i32 {
        return 7
    }

    pub fn NearPlain(self) { }
}

pub class NearWide {
    pub fn area(const self) -> i64 {
        return 7
    }

    pub fn NearWide(self) { }
}

pub class NearMore {
    pub fn area(const self, n: i32) -> i32 {
        return 7
    }

    pub fn NearMore(self) { }
}

pub class NearFixed {
    pub static fn area() -> i32 {
        return 7
    }

    pub fn NearFixed(self) { }
}

pub class NearNone {
    pub fn NearNone(self) { }
}

pub class NearOwn impl Shape {
    priv fn area(const self) -> i32 {
        return 7
    }

    pub fn NearOwn(self) { }
}

pub class NearOwnPlain impl Shape {
    fn area(const self) -> i32 {
        return 7
    }

    pub fn NearOwnPlain(self) { }
}

fn <T> answer(const x: T) -> i32 {
    eval if T impl Shape {
        return x.area()
    } else {
        return 0
    }
}

fn <T> negated(const x: T) -> i32 {
    eval if !(T impl Shape) {
        return 1
    }

    return 0
}

// The question is asked in a generic the untaken test leads to.
fn <T> through(const x: T) -> i32 {
    eval if T impl Shape {
        return 1
    } else {
        return answer(x) + 2
    }
}

fn <T> chosen(const x: T) -> bool {
    return eval if T impl Shape => true else => false
}

class <T> Holder {
    pub fn Holder(self) { }
    pub fn holds(const self) -> bool {
        eval if T impl Shape {
            return true
        }

        return false
    }
}

// A generic body could call it unseen, so it implements nothing.
class Gone {
    pub fn Gone(self) { }
    @unavailable("gone")
    pub fn area(const self) -> i32 {
        return 7
    }
}

// Every kind of member the visibility decides.
interface Make {
    fn Make(self, n: i32)
}

class MakePub {
    pub fn MakePub(self) { }
    pub fn MakePub(self, n: i32) { }
}

class MakePlain {
    pub fn MakePlain(self) { }
    fn MakePlain(self, n: i32) { }
}

class MakeWide {
    pub fn MakeWide(self) { }
    pub fn MakeWide(self, n: i64) { }
}

interface Put {
    fn <U> put(const self, u: U) -> i32
}

class PutPub {
    pub fn PutPub(self) { }
    pub fn <U> put(const self, u: U) -> i32 {
        return 1
    }
}

class PutPlain {
    pub fn PutPlain(self) { }
    fn <U> put(const self, u: U) -> i32 {
        return 1
    }
}

class PutNone {
    pub fn PutNone(self) { }
}

interface Sides {
    static fn sides() -> i32
}

class SidesPub {
    pub fn SidesPub(self) { }
    pub static fn sides() -> i32 {
        return 4
    }
}

class SidesPlain {
    pub fn SidesPlain(self) { }
    static fn sides() -> i32 {
        return 4
    }
}

interface Plus {
    fn op + (const self, const o: Self) -> i32
}

class PlusPub {
    pub fn PlusPub(self) { }
    pub fn op + (const self, const o: PlusPub) -> i32 {
        return 1
    }
}

class PlusPlain {
    pub fn PlusPlain(self) { }
    fn op + (const self, const o: PlusPlain) -> i32 {
        return 1
    }
}

fn <T> makes(const x: T) -> bool {
    return eval if T impl Make => true else => false
}

fn <T> puts(const x: T) -> bool {
    return eval if T impl Put => true else => false
}

fn <T> sided(const x: T) -> bool {
    return eval if T impl Sides => true else => false
}

fn <T> adds(const x: T) -> bool {
    return eval if T impl Plus => true else => false
}

fn main() -> i32 {
    std::println(
        f"near {answer(NearFits())} {answer(NearMut())} {answer(NearPriv())} {answer(NearPlain())} {answer(NearWide())} {answer(NearMore())} {answer(NearFixed())} {answer(NearNone())} {answer(NearOwn())} {answer(NearOwnPlain())}",
    )

    std::println(
        f"far {answer(FarFits())} {answer(FarMut())} {answer(FarPriv())} {answer(FarPlain())} {answer(FarWide())} {answer(FarMore())} {answer(FarFixed())} {answer(FarNone())} {answer(FarOwn())} {answer(FarOwnPlain())}",
    )

    std::println(
        f"near {negated(NearFits())} {negated(NearMut())} {negated(NearPriv())} {negated(NearPlain())} {negated(NearWide())} {negated(NearMore())} {negated(NearFixed())} {negated(NearNone())} {negated(NearOwn())} {negated(NearOwnPlain())}",
    )

    std::println(
        f"far {through(FarFits())} {through(FarMut())} {through(FarPriv())} {through(FarPlain())} {through(FarWide())} {through(FarMore())} {through(FarFixed())} {through(FarNone())} {through(FarOwn())} {through(FarOwnPlain())}",
    )

    std::println(f"module {answer(ModProt())} {answer(ModPlain())}")
    std::println(f"gone {negated(Gone())}")
    std::println(f"one instance {far_answer(FarPlain())} {far_plain()}")
    std::println(
        f"holder {Holder<NearFits>().holds()} {Holder<NearPlain>().holds()} {Holder<FarPlain>().holds()} {Holder<FarOwn>().holds()}",
    )

    std::println(
        f"chosen {chosen(NearFits())} {chosen(NearPlain())} {chosen(FarPlain())} {chosen(FarOwnPlain())}",
    )

    std::println(
        f"make {makes(MakePub())} {makes(MakePlain())} {makes(MakeWide())}",
    )

    std::println(f"put {puts(PutPub())} {puts(PutPlain())} {puts(PutNone())}")
    std::println(f"sides {sided(SidesPub())} {sided(SidesPlain())}")
    std::println(f"plus {adds(PlusPub())} {adds(PlusPlain())}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: near 7 0 0 0 0 0 0 0 7 7
// CHECK-NEXT: far 7 0 0 0 0 0 0 0 7 7
// CHECK-NEXT: near 0 1 1 1 1 1 1 1 0 0
// CHECK-NEXT: far 1 2 2 2 2 2 2 2 1 1
// CHECK-NEXT: module 0 0
// CHECK-NEXT: gone 1
// CHECK-NEXT: one instance 0 0
// CHECK-NEXT: holder true false false true
// CHECK-NEXT: chosen true false false true
// CHECK-NEXT: make true false false
// CHECK-NEXT: put true false false
// CHECK-NEXT: sides true false
// CHECK-NEXT: plus true false
