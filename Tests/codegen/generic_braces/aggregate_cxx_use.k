// A record with a specialization that has a constructor stays the C++ aggregate
// it is by itself: a C++ file builds it from braces, by place and by name. The
// generic function beside it builds both, in two C++ files that include one
// header.

pub struct <T> S { pub var a: i32 = 0; pub var b: i32 = 0 }
pub struct <T> S<*T> {
    pub var b: i32 = 0
    pub var a: i32 = 0
    fn S(self, k: i32) { }
}

pub fn <T> make(t: T) -> S<T> {
    return S<T> { a: 1, b: 2 }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: printf '#include "aggregate_cxx_use.hh"\nnamespace m = ::aggregate_cxx_use;\nstatic_assert(__is_aggregate(m::S<int>) && !__is_aggregate(m::S<int *>));\nm::S<int> p{1, 2};\nm::S<int> q{.a = 1};\nint f(int *x) { return m::make(1).a + m::make(x).b; }\n' > %t.d/one.cc
// RUN: printf '#include "aggregate_cxx_use.hh"\nint g(int *x) { return ::aggregate_cxx_use::make(x).a; }\n' > %t.d/two.cc
// RUN: %clangxx --target=x86_64-linux-gnu -std=c++23 -fsyntax-only -I %t.d/h -I %S/../../../Lib %t.d/one.cc
// RUN: %clangxx --target=x86_64-linux-gnu -std=c++23 -fsyntax-only -I %t.d/h -I %S/../../../Lib %t.d/two.cc
