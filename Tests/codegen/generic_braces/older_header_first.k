// A header with a record that braces in a generic body build by field name
// is complete whatever Kairo header the C++ file includes before it, one that
// carries only the older helpers included.

pub struct <T> P { pub var a: i32 = 0; pub var b: i32 = 0 }
pub struct <T> P<*T> {
    pub var b: i32 = 0
    pub var a: i32 = 0
    fn P(self, k: i32) { }
}

pub fn <T> make(t: T) -> P<T> {
    return P<T> { a: 1, b: 2 }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: printf '#include "older_helpers.hh"\n#include "older_header_first.hh"\nnamespace m = ::older_header_first;\nint f(int *p) { return m::make(1).a + m::make(p).b; }\n' > %t.d/use.cc
// RUN: %clangxx --target=x86_64-linux-gnu -std=c++23 -fsyntax-only -I %S/inputs -I %t.d/h -I %S/../../../Lib %t.d/use.cc
// RUN: printf '#include "older_header_first.hh"\n#include "older_helpers.hh"\nint f(int *p) { return ::older_header_first::make(p).a; }\n' > %t.d/last.cc
// RUN: %clangxx --target=x86_64-linux-gnu -std=c++23 -fsyntax-only -I %S/inputs -I %t.d/h -I %S/../../../Lib %t.d/last.cc
