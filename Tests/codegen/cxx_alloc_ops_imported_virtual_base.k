// A Kairo class whose only virtual destructor is an imported C++ base's:
// C++ emits its deleting destructor in the module's own object, so the
// class carries the allocation operators there and `delete` through the base
// frees through Kairo's allocator. A class that derives a C++ base without
// a virtual destructor does not need them.

ffi "c++" import "inputs/cxx_virtual_base.h"

pub class Square derives CxxVirtualBase {
    pub var side: i32

    pub fn Square(self, side: i32) {
        self.side = side
    }

    override fn area(const self) -> i32 = self.side * self.side
}

pub class Plain derives CxxPlainBase {
    pub var k: i32

    pub fn Plain(self) {
        self.k = 1
    }
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: { %kairo %s -c --cache-dir %t.d --print-ir-no-deps 2>/dev/null || true; } | %FileCheck %s
// CHECK:     class Square: public::CxxVirtualBase {
// CHECK:     static void * operator new(
// CHECK:     class Plain: public::CxxPlainBase {
// CHECK-NOT: operator new
// CHECK:     Plain() noexcept;
