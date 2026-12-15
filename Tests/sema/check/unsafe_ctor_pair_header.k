// What a C++ caller sees of a safe and an unsafe constructor with the same
// parameters: two constructors, the unsafe one taking
// `::builtin::__builtin_unsafe_t` last, which the caller passes to reach it.
// A lone unsafe constructor keeps its own parameters.

pub class Box {
    pub var v: i32 = 0
    pub fn Box(self, x: i32) {
        self.v = x
    }

    pub fn Box(self, x: i32) unsafe {
        self.v = x + 100
    }
}

pub class Lone {
    pub var v: i32 = 0
    pub fn Lone(self, x: i32) unsafe {
        self.v = x + 100
    }
}

// --- lit wiring ---
// REQUIRES: kcc
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: %FileCheck %s --input-file=%t.d/h/unsafe_ctor_pair_header.hh
// CHECK: Box(signed int x) noexcept;
// CHECK-NEXT: Box(signed int x,{{ ?}}::builtin::__builtin_unsafe_t __kairo_unsafe) noexcept;
// CHECK: Lone(signed int x) noexcept;
// RUN: printf '#include "h/unsafe_ctor_pair_header.hh"\nusing B = ::unsafe_ctor_pair_header::Box;\nusing L = ::unsafe_ctor_pair_header::Lone;\nint main() { B a(1); B b(1, ::builtin::__builtin_unsafe_t{}); L c(1); return a.v == 1 && b.v == 101 && c.v == 101 ? 0 : 1; }\n' > %t.d/use.cc
// RUN: %kcc -std=c++23 -I %t.d -I %t.d/h %t.d/use.cc %s -o %t.exe
// RUN: %t.exe
