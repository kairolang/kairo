// An f-string that prints a container is SC162E at its hole when an element,
// a key or a value has a method of `Repr`'s or `ToString`'s name that does not
// fit it, as the element's own hole is: in a list, a slice, a map, a `T?`, a
// container in a container, a struct's field, a class that derives a container
// and a generic body's instance. A container that is only named, one of
// elements with no such method, and one that converts by itself are no error.

class Mutable {
    pub fn repr(self) -> string = "m"
}

class Hidden {
    fn repr(const self) -> string = "h"
}

class MutableAs {
    pub fn op as (self) -> string = "a"
}

class Bare {
    pub var n: i32 = 0
}

struct Holder {
    var m: [Mutable]
}

struct Tree {
    var kids: [Tree]
}

class Many derives [Mutable] {
    pub fn Many(self) { }
}

class Said derives [Mutable] {
    pub fn Said(self) { }
    pub fn repr(const self) -> string = "said"
}

fn <T> show(const x: T) -> string {
    return f"{x}"
}

fn bad(const a: [Mutable],
       const b: [Hidden],
       const c: {i32: MutableAs},
       const h: Holder,
       const m: Many) {
    var s1 = f"{a}"
    var s2 = f"{b[..]}"
    var s3 = f"{c}"
    var s4 = f"{h}"
    var s5 = f"{m}"
    var s6 = show(a)
}

fn nested(const a: [[Mutable]], const b: [Mutable?]) {
    var s1 = f"{a}"
    var s2 = f"{b}"
}

fn good(const a: [Mutable],
        const b: [Bare],
        const t: Tree,
        const s: Said,
        const f: [[Mutable; 2]]) {
    var n  = a.size() + f.size()
    var s1 = f"{n} {b} {t} {s} {show(s)}"
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck --input-file=%t.out %s
// RUN: grep -c "error \[" %t.out | %FileCheck %s --check-prefix=COUNT
// COUNT: {{^}}8{{$}}

// CHECK-DAG: fstring_container_misfit.k:50:17: error [SC162E]: 'Mutable' does not conform to 'Repr': no member 'repr' with the requirement's signature
// CHECK-DAG: fstring_container_misfit.k:51:17: error [SC162E]: 'Hidden' does not conform to 'Repr': its 'repr' is not public, and its file declares no 'impl Repr'
// CHECK-DAG: fstring_container_misfit.k:52:17: error [SC162E]: 'MutableAs' does not conform to 'ToString': no member 'op as' with the requirement's signature
// CHECK-DAG: fstring_container_misfit.k:53:17: error [SC162E]: 'Mutable' does not conform to 'Repr'
// CHECK-DAG: fstring_container_misfit.k:54:17: error [SC162E]: 'Mutable' does not conform to 'Repr'
// CHECK-DAG: fstring_container_misfit.k:55:14: error [SC162E]: 'Mutable' does not conform to 'Repr'
// CHECK-DAG: fstring_container_misfit.k:59:17: error [SC162E]: 'Mutable' does not conform to 'Repr'
// CHECK-DAG: fstring_container_misfit.k:60:17: error [SC162E]: 'Mutable' does not conform to 'Repr'
