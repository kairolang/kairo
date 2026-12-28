// An f-string prints a value whose type conforms to the builtin interface
// `Repr` through its `repr`, ahead of its `op as` to string: a class, a
// struct, an enum with payloads, a type of another module, a
// conformance declared by `impl` with a private method, a nullable proven to
// hold a value, a struct's field, and each of them again where the type is an
// inferred generic argument. `Repr` is a bound like any other interface.

import self::inputs::repr_interface_lib::*
import std::io::println

class Both {
    pub var n: i32 = 1

    pub fn repr(const self) -> string {
        return "both-repr"
    }

    pub fn op as (const self) -> string {
        return "both-as"
    }
}

class OnlyAs {
    pub var n: i32 = 1

    pub fn op as (const self) -> string {
        return "only-as"
    }
}

struct Pt {
    var x: i32
}

extend Pt {
    pub fn repr(const self) -> string {
        return f"pt{self.x}"
    }
}

enum Shape {
    Dot,
    Line { n: i32 },
}

extend Shape impl Repr {
    fn repr(const self) -> string {
        return "shape"
    }
}

struct Holder {
    var p: Pt
    var b: Both
}

fn <T> show(const x: T) -> string {
    return f"{x}"
}

fn <T impl Repr> bounded(const x: T) -> string {
    return f"<{x}>"
}

fn maybe(p: Pt?) -> string {
    if p == null {
        return "none"
    }

    return f"{p}"
}

fn main() -> i32 {
    var both  = Both()
    var as_   = OnlyAs()
    var pt    = Pt { x: 3 }
    var shape = Shape::Line { n: 4 }
    var far   = Far(5)
    var kept  = Kept(6)
    println(f"{both} {show(both)} {bounded(both)} {both:?}")
    println(f"{as_} {show(as_)}")
    println(f"{pt} {show(pt)} {bounded(pt)}")
    println(f"{shape} {show(shape)} {bounded(shape)}")
    println(f"{far} {show(far)} {bounded(far)}")
    println(f"{kept} {bounded(kept)}")
    println(f"{maybe(Pt { x: 8 })} {maybe(null)}")
    println(f"{Holder { p: Pt { x: 9 }, b: Both() }}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      both-repr both-repr <both-repr> "both-repr"
// CHECK-NEXT: only-as only-as
// CHECK-NEXT: pt3 pt3 <pt3>
// CHECK-NEXT: shape shape <shape>
// CHECK-NEXT: far5 far5 <far5>
// CHECK-NEXT: kept6 <kept6>
// CHECK-NEXT: pt8 none
// CHECK-NEXT: Holder { p: "pt9", b: "both-repr" }
