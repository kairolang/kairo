// A variable with no initializer runs the constructor of its type: one written
// for the type, for its base, for each element, for a member, or by a C++
// class, union or template under any name. A function that declares one has
// that constructor's effects.

ffi "c++" import "inputs/no_initializer.hh"

import std::io::println

type Alias = Of<i32>

struct Id {
    var v: i32
    fn Id(self) {
        made += 1
        self.v = made
    }
}

class Base {
    pub var v: i32
    pub fn Base(self) {
        made += 1
        self.v = made
    }
}

class Derived derives Base { }
struct Holder { var r: Id }
class OfPlain derives Plain { pub var z: i32 = 1 }

@no_inline
fn own() -> i32 {
    var d: Id
    return 1
}

@no_inline
fn base() -> i32 {
    var d: Derived
    return d.v
}

@no_inline
fn base_called() -> i32 {
    var d = Derived()
    return d.v
}

@no_inline
fn elements() -> i32 {
    var d: [Id; 2]
    return d[1].v
}

@no_inline
fn in_tuple() -> i32 {
    var d: (Id, i32)
    return 1
}

@no_inline
fn member() -> i32 {
    var d: Holder
    return d.r.v
}

@no_inline
fn cxx_base() -> i32 {
    var d: OfPlain
    return d.z
}

@no_inline
fn cxx_below() -> i32 {
    var d: Below
    return 1
}

@no_inline
fn cxx_elements() -> i32 {
    var d: [Plain; 2]
    return 1
}

@no_inline
fn cxx_unnamed() -> i32 {
    var d: Unnamed
    return d.v
}

@no_inline
fn cxx_union() -> i32 {
    var d: Either
    return 1
}

@no_inline
fn cxx_unnamed_union() -> i32 {
    var d: WithUnion
    return 1
}

@no_inline
fn cxx_nested() -> i32 {
    var d: Outside::Inside
    return d.v
}

@no_inline
fn cxx_template() -> i32 {
    var d: Of<i32>
    return d.v
}

@no_inline
fn cxx_alias() -> i32 {
    var d: Alias
    return d.v
}

@no_inline
fn cxx_template_nested() -> i32 {
    var d: Of<i32>::Inside
    return d.v
}

fn count(const name: string) {
    println(f"{name} {made}")
    made = 0
}

fn main() -> i32 {
    own()
    count("own")
    base()
    count("base")
    base_called()
    count("base_called")
    elements()
    count("elements")
    in_tuple()
    count("in_tuple")
    member()
    count("member")
    cxx_base()
    count("cxx_base")
    cxx_below()
    count("cxx_below")
    cxx_elements()
    count("cxx_elements")
    cxx_unnamed()
    count("cxx_unnamed")
    cxx_union()
    count("cxx_union")
    cxx_unnamed_union()
    count("cxx_unnamed_union")
    cxx_nested()
    count("cxx_nested")
    cxx_template()
    count("cxx_template")
    cxx_alias()
    count("cxx_alias")
    cxx_template_nested()
    count("cxx_template_nested")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK:      own 1
// CHECK-NEXT: base 1
// CHECK-NEXT: base_called 1
// CHECK-NEXT: elements 2
// CHECK-NEXT: in_tuple 1
// CHECK-NEXT: member 1
// CHECK-NEXT: cxx_base 1
// CHECK-NEXT: cxx_below 1
// CHECK-NEXT: cxx_elements 2
// CHECK-NEXT: cxx_unnamed 1
// CHECK-NEXT: cxx_union 1
// CHECK-NEXT: cxx_unnamed_union 1
// CHECK-NEXT: cxx_nested 1
// CHECK-NEXT: cxx_template 1
// CHECK-NEXT: cxx_alias 1
// CHECK-NEXT: cxx_template_nested 1
