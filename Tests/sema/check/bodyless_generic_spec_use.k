// A generic function, or a member template of a class that is not generic,
// with no body in any file: an instance a specialization covers runs the
// specialization's body; any other instance is an error at the use, with a
// note at the declaration. A use in a generic body whose arguments are its
// own parameters is not decided there.

fn <T> width() -> i32
fn <> width<i32>() -> i32 {
    return 4
}

fn <T> nowhere() -> i32

class C {
    fn <U> m(self) -> i32
}

extend C {
    fn <> m<i32>(self) -> i32 {
        return 5
    }
}

fn <T> through() -> i32 {
    return width<T>()
}

fn main() -> i32 {
    var c = C()
    var r = width<i32>() + c.m<i32>() + through<i32>()
    r += width<u8>()
    r += nowhere<i32>()
    r += c.m<u8>()
    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: bodyless_generic_spec_use.k:31:10: error [SC001E]: 'width' is used but no file defines it; each instance of a generic function is made from its body, and no specialization covers this one
// CHECK: bodyless_generic_spec_use.k:7:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 'width' is forward-declared here and never defined
// CHECK: bodyless_generic_spec_use.k:32:10: error [SC001E]: 'nowhere' is used but no file defines it; each instance of a generic function is made from its body, and no specialization covers this one
// CHECK: bodyless_generic_spec_use.k:12:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 'nowhere' is forward-declared here and never defined
// CHECK: bodyless_generic_spec_use.k:33:12: error [SC001E]: 'm' is used but no file defines it; each instance of a member template is made from its body, and no specialization covers this one
// CHECK: bodyless_generic_spec_use.k:15:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 'm' is forward-declared here and never defined
