// The attributes of the unsafe constructor of a safe and unsafe pair stay
// with it: `@deprecated` warns at `unsafe Box(2)` and not at `Box(1)`, and
// `@always_inline` is on the form that takes the tag, which has the body.

import std::io::println

class Box {
    pub var v: i32 = 0
    pub fn Box(self, x: i32) {
        println(f"safe {x}")
        self.v = x
    }

    @deprecated("use Box(x)")
    @always_inline
    pub fn Box(self, x: i32) unsafe {
        println(f"unsafe {x}")
        self.v = x + 100
    }
}

fn main() -> i32 {
    var a = Box(1)
    var b = unsafe Box(2)
    return b.v - a.v - 101
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG: unsafe_ctor_pair_attrs.k:24:20: warning [SC146W]: 'Box' is deprecated: use Box(x)
// DIAG-NEXT: unsafe_ctor_pair_attrs.k:14:5: note [I900N]: 'Box' was marked deprecated here
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX-DAG: {{^ *}}Box(signed int x) noexcept;
// CXX-DAG: __attribute{{(__)?}}((always_inline)) Box(signed int x,{{ ?}}::builtin::__builtin_unsafe_t __kairo_unsafe) noexcept;
// CXX-DAG: __attribute{{(__)?}}((always_inline)) Box::Box(signed int x,{{ ?}}::builtin::__builtin_unsafe_t __kairo_unsafe) noexcept {

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --check-prefix=DIAG
// RUN: %t.exe | %FileCheck %s
// CHECK: safe 1
// CHECK-NEXT: unsafe 2
