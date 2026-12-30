// A type an f-string prints that has a method of the asked interface's name
// which does not fit it is SC162E at the hole: a mutable `self`, a method that
// is not public, a parameter, another result, in the type's body, an extension
// or another module. `Repr` is asked first, and `ToString` only when `Repr`
// has no method of its name and the hole is not `{x:?}`. A struct's field and
// a generic body's instance are asked the same way. A type with no such method,
// or with an `op as` to another type, prints as before, and `T impl Repr` as a
// value is false with no error.

import self::inputs::repr_misfit_lib::*

class Mutable {
    pub fn repr(self) -> string = "m"
}

class Hidden {
    fn repr(const self) -> string = "h"
}

struct Param {
    var n: i32
}

extend Param {
    pub fn repr(const self, wide: bool) -> string = "p"
}

enum Payload {
    None,
    Some { v: i32 },
}

extend Payload {
    pub fn repr(const self) -> i32 = 1
}

class MutableAs {
    pub fn op as (self) -> string = "a"
}

class ToInt {
    pub fn op as (const self) -> i32 = 1
}

class Bare {
    pub var n: i32 = 0
}

struct Holder {
    var m: Mutable
}

fn <T> show(const x: T) -> string {
    return f"{x}"
}

fn bad(a: Mutable, b: Hidden, c: Param, d: Payload, g: MutableAs, h: Holder, i: FarHidden) {
    var s1 = f"{a}"
    var s2 = f"{b}"
    var s3 = f"{c}"
    var s4 = f"{d}"
    var s5 = f"{g}"
    var s6 = f"{h}"
    var s7 = f"{i}"
    var s8 = show(a)
}

fn good(g: MutableAs, t: ToInt, b: Bare) {
    var s1 = f"{g:?}"
    var s2 = f"{t} {b} {show(t)} {show(b)}"
    var s3 = has_repr<Mutable>()
}

fn <T> has_repr() -> bool {
    eval if T impl Repr {
        return true
    } else {
        return false
    }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck --input-file=%t.out %s
// RUN: grep -c "error \[" %t.out | %FileCheck %s --check-prefix=COUNT
// COUNT: {{^}}8{{$}}

// CHECK-DAG: fstring_repr_misfit.k:58:17: error [SC162E]: 'Mutable' does not conform to 'Repr': no member 'repr' with the requirement's signature
// CHECK-DAG: fix-it:"{{.*}}fstring_repr_misfit.k":{13:17-13:17}:"const "
// CHECK-DAG: fstring_repr_misfit.k:13:12: note [I900N]: 'repr' is declared here, with a signature other than the requirement's
// CHECK-DAG: fstring_repr_misfit.k:59:17: error [SC162E]: 'Hidden' does not conform to 'Repr': its 'repr' is not public, and its file declares no 'impl Repr'
// CHECK-DAG: fix-it:"{{.*}}fstring_repr_misfit.k":{17:5-17:5}:"pub "
// CHECK-DAG: fstring_repr_misfit.k:60:17: error [SC162E]: 'Param' does not conform to 'Repr': no member 'repr' with the requirement's signature
// CHECK-DAG: fstring_repr_misfit.k:25:12: note [I900N]: 'repr' is declared here, with a signature other than the requirement's
// CHECK-DAG: fstring_repr_misfit.k:61:17: error [SC162E]: 'Payload' does not conform to 'Repr': no member 'repr' with the requirement's signature
// CHECK-DAG: fstring_repr_misfit.k:34:12: note [I900N]: 'repr' is declared here, with a signature other than the requirement's
// CHECK-DAG: fstring_repr_misfit.k:62:17: error [SC162E]: 'MutableAs' does not conform to 'ToString': no member 'op as' with the requirement's signature
// CHECK-DAG: fstring_repr_misfit.k:38:15: note [I900N]: 'op as' is declared here, with a signature other than the requirement's
// CHECK-DAG: fstring_repr_misfit.k:63:17: error [SC162E]: 'Mutable' does not conform to 'Repr': no member 'repr' with the requirement's signature
// CHECK-DAG: fstring_repr_misfit.k:64:17: error [SC162E]: 'FarHidden' does not conform to 'Repr': its 'repr' is not public, and its file declares no 'impl Repr'
// CHECK-DAG: fstring_repr_misfit.k:65:14: error [SC162E]: 'Mutable' does not conform to 'Repr': no member 'repr' with the requirement's signature
// CHECK-DAG: fstring_repr_misfit.k:54:15: note [I900N]: this hole is '{{.*}}', which is '{{.*}}Mutable{{.*}}' in 'show<{{.*}}Mutable>'
