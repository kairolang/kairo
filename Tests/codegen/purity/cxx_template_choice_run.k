// C++ overload resolution may choose a template, or a specialization, that no
// part of the Kairo expression names: for a copy of a class whose copy is
// trivial, for an assignment, for an operator of an enum. The function around
// it has the effects of what C++ runs, wherever the copy stands and whatever
// name the type is written by.

ffi "c++" import "inputs/template_choice.hh"

import std::io::println

struct Holder { var t: Taker }

@no_inline
fn local() -> i32 {
    var a: Taker
    var b        = a
    return 1
}

@no_inline
fn aliased() -> i32 {
    var a: TakerName
    var b: TakerName = a
    return 1
}

@no_inline
fn through(const p: *Taker) -> i32 {
    var b = *p
    return 1
}

@no_inline
fn given(const p: *Taker) -> Taker {
    return *p
}

@no_inline
fn returned(const p: *Taker) -> i32 {
    given(p)
    return 1
}

@no_inline
fn takes(t: Taker) -> i32 {
    return 1
}

@no_inline
fn argument() -> i32 {
    var a: Taker
    return takes(a)
}

@no_inline
fn field() -> i32 {
    var a: Taker
    var h        = Holder { t: a }
    return 1
}

@no_inline
fn cxx_field() -> i32 {
    var a: Taker
    var g        = Aggregate { t: a, k: 1 }
    return g.k
}

@no_inline
fn pair() -> i32 {
    var a: Taker
    var t        = (a, 1)
    return 1
}

@no_inline
fn elements() -> i32 {
    var a: Taker
    var e: [Taker; 2] = [a, a]
    return 1
}

@no_inline
fn assigned() -> i32 {
    var a: Setter
    var b: Setter
    a = b
    return 1
}

@no_inline
fn constant_argument(const p: *Counted) -> i32 {
    return by_const(*p)
}

@no_inline
fn either(x: Flag) -> i32 {
    return x | Flag::fb
}

@no_inline
fn either_aliased(x: FlagName) -> i32 {
    return x | Flag::fb
}

@no_inline
fn inverted(x: Flag) -> i32 {
    return ~x
}

@no_inline
fn started() -> i32 {
    var s: Start<i32>
    return 1
}

fn show(const what: string) {
    println(f"{what} {runs > 0}")
    runs = 0
}

fn main() -> i32 {
    var a: Taker
    var c: Counted
    local()
    show("local")
    aliased()
    show("aliased")
    through(&a)
    show("through")
    returned(&a)
    show("returned")
    argument()
    show("argument")
    field()
    show("field")
    cxx_field()
    show("cxx_field")
    pair()
    show("pair")
    elements()
    show("elements")
    assigned()
    show("assigned")
    constant_argument(&c)
    show("constant_argument")
    either(Flag::fa)
    show("either")
    either_aliased(Flag::fa)
    show("either_aliased")
    inverted(Flag::fa)
    show("inverted")
    started()
    show("started")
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
// CHECK:      local true
// CHECK-NEXT: aliased true
// CHECK-NEXT: through true
// CHECK-NEXT: returned true
// CHECK-NEXT: argument true
// CHECK-NEXT: field true
// CHECK-NEXT: cxx_field true
// CHECK-NEXT: pair true
// CHECK-NEXT: elements true
// CHECK-NEXT: assigned true
// CHECK-NEXT: constant_argument true
// CHECK-NEXT: either true
// CHECK-NEXT: either_aliased true
// CHECK-NEXT: inverted true
// CHECK-NEXT: started true
