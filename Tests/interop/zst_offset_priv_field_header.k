// A C++ file that includes the header of a module whose records mix `priv`,
// `pub` and zero-sized fields is not warned about the offsets the header
// asks for: the class's own and its instance's static_assert.

pub struct Marker { }

pub class Plain {
    priv var a: i64
    pub var  m: Marker
    pub var  b: i64

    pub fn Plain(self) {
        self.a = 1
        self.b = 2
    }
}

pub class <T impl Copy> Mixed {
    priv var a: T
    pub var  m: Marker
    pub var  b: T

    pub fn Mixed(self, a: T, b: T) {
        self.a = a
        self.b = b
    }
}

pub fn pair() -> Mixed<i64> {
    return Mixed<i64>(1, 2)
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: printf '#include "zst_offset_priv_field_header.hh"\nnamespace m = ::zst_offset_priv_field_header;\nlong use(m::Plain &p, m::Mixed<long> &x) { return (long)&p.m.get() + (long)&x.m.get(); }\n' > %t.d/use.cc
// RUN: %clangxx --target=x86_64-linux-gnu -std=c++23 -Wall -Werror=invalid-offsetof -fsyntax-only -I %t.d/h -I %S/../../Lib %t.d/use.cc
// the includer's own offsetof still warns
// RUN: printf '#include "zst_offset_priv_field_header.hh"\nint own() { return __builtin_offsetof(::zst_offset_priv_field_header::Plain, b); }\n' > %t.d/own.cc
// RUN: %clangxx --target=x86_64-linux-gnu -std=c++23 -fsyntax-only -I %t.d/h -I %S/../../Lib %t.d/own.cc 2>&1 | %FileCheck %s
// CHECK: own.cc:2:{{[0-9]+}}: warning: 'offsetof' on non-standard-layout type
