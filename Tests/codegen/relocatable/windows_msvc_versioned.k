// A versioned MSVC triple is the Microsoft C++ ABI too: `trivial_abi` is not
// written, and `@overlap` is spelled the way that ABI honours it.

@relocatable
class Handle {
    pub var a: usize

    pub fn Handle(self, a: usize) {
        self.a = a
    }

    @move pub fn Handle(self, other: Self) {
        self.a  = other.a
        other.a = 0
    }

    pub fn op finally (self) { }
}

struct Empty { }

struct Pair {
    @overlap pub var e: Empty
    pub var          x: u32
}

fn main() -> i32 {
    var h = Handle(1 as usize)
    var p = Pair { e: Empty{}, x: 2 }
    return (h.a + p.x as usize) as i32
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, sysroot-x86_64-windows-msvc
// RUN: %kairo %s --print-ir --target=x86_64-pc-windows-msvc19.30.0 > %t.ir
// RUN: %FileCheck %s < %t.ir
// RUN: %FileCheck %s --check-prefix=NUA < %t.ir
// CHECK-NOT: trivial_abi
// CHECK:     class Handle {
// CHECK-NOT: trivial_abi
// NUA-NOT: {{\[\[}}no_unique_address
// NUA:     msvc::no_unique_address
// NUA-NOT: {{\[\[}}no_unique_address
