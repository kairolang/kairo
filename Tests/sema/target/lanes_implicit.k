// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// The by-value rule holds for every call from one function to another of the file, the
// implicit ones included: a constructor and an operator method that take a
// 256-bit vector by value are built at the file's level, so a
// `@target("avx2")` function cannot pass or take one. Through a
// pointer, and between two functions with the same features, it is fine.

class W {
    pub var v: __builtin_f32x8

    pub fn W(self, a: __builtin_f32x8) { self.v = a }

    pub fn op + (self, o: W) -> __builtin_f32x8 { return self.v + o.v }
}

class Hot {
    pub var v: __builtin_f32x8

    @target("avx2")
    pub fn Hot(self, a: __builtin_f32x8) { self.v = a }
}

class Ptr {
    pub var v: __builtin_f32x8

    pub fn Ptr(self, a: *__builtin_f32x8) { self.v = *a }
}

@target("avx2")
fn hot(p: *__builtin_f32x8) {
    // CHECK: lanes_implicit.k:[[@LINE+1]]:13: error [SC001E]: '__builtin_f32x8' is passed by value between 'hot' (built with 'avx') and 'W' (built without)
    var w = W(*p)
    // CHECK: lanes_implicit.k:[[@LINE+1]]:10: error [SC001E]: 'W' is passed by value between 'hot' (built with 'avx') and 'op +' (built without)
    *p = w + w
    var q = Ptr(p)
    var h = Hot(*p)
}
