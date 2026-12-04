// An eval function, and a member template of a class, is needed whole by
// every use: a call is evaluated from its body, an instance is made from it.
// One that no file defines is an error at each use, with a note at the
// declaration. Defined out of line, or never used, it is fine. A generic
// primary with no body of its own may be served by a specialization, and a
// plain function with no body is left to the linker.

class Gauge {
    pub var v: i32

    pub eval static fn sq(v: i32) -> i32
    pub eval fn tw(const self) -> i32
    pub fn <U> conv(const self, u: U) -> i32
    pub eval static fn unused(v: i32) -> i32
    pub eval static fn cube(v: i32) -> i32
    pub fn <U> keep(const self, u: U) -> i32
}

eval static fn Gauge::cube(v: i32) -> i32 {
    return v * v * v
}

fn <U> Gauge::keep(const self, u: U) -> i32 {
    return self.v
}

eval fn free_eval(x: i32) -> i32
fn <T> width() -> i32
fn <> width<i32>() -> i32 { return 4 }
fn plain(x: i32) -> i32

eval K: i32 = Gauge::sq(3)

fn main() -> i32 {
    var g = Gauge { v: 4 }
    var r = K
    r += g.tw()
    r += g.conv<i32>(1)
    r += g.conv(2)
    r += free_eval(1)
    r += width<i32>()
    r += Gauge::cube(2)
    r += g.keep(1)
    r += plain(3)
    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: undefined_function_use.k:32:22: error [SC001E]: 'sq' is used but no file defines it; an eval function is evaluated from its body
// CHECK: undefined_function_use.k:11:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 'sq' is forward-declared here and never defined
// CHECK: undefined_function_use.k:37:12: error [SC001E]: 'tw' is used but no file defines it; an eval function is evaluated from its body
// CHECK: undefined_function_use.k:12:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 'tw' is forward-declared here and never defined
// CHECK: undefined_function_use.k:38:12: error [SC001E]: 'conv' is used but no file defines it; each instance of a member template is made from its body
// CHECK: undefined_function_use.k:13:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 'conv' is forward-declared here and never defined
// CHECK: undefined_function_use.k:39:12: error [SC001E]: 'conv' is used but no file defines it; each instance of a member template is made from its body
// CHECK: undefined_function_use.k:40:10: error [SC001E]: 'free_eval' is used but no file defines it; an eval function is evaluated from its body
// CHECK: undefined_function_use.k:27:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 'free_eval' is forward-declared here and never defined
