import lib::*

class Square derives Shape {
    fn Square(self, a: void, v: i32, w: i32) {
        Shape::Shape(self, a, v, w)
    }

    override fn area(const self, a: void, x: i32) -> i32 {
        return Shape::area(self, a, x) * 2
    }
}

fn make() -> i32 {
    var s = Shape((), 2, 3)
    return s.v
}

fn through(s: *const Shape) -> i32 {
    return s->area((), 1)
}

fn main() -> i32 {
    var s = Shape((), 2, 3)
    var q = Square((), 2, 2)
    // 6 + (6 + 1) + (4 + 1) * 2 == 23
    return make() + through(const &s) + through(const &q)
}

// --- lit wiring -----------------------------------------------------------
// The constructor's twin takes the two `i32`s, in the importer too: no slot
// for the `void` argument. The virtual call goes through the vtable; the
// qualified one is a direct call of the twin.
//
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d/run
// RUN: %t.exe; test $? -eq 23
// RUN: %kairo %s -O2 -o %t.exe --cache-dir %t.d/run2
// RUN: %t.exe; test $? -eq 23
// RUN: %kairo %s -O0 --emit=llvm-ir --target=aarch64-linux-gnu --cache-dir %t.d/ir
// RUN: %FileCheck %s --check-prefix=CTOR < %t.d/ir/main.ll
// RUN: %FileCheck %s --check-prefix=VIRT < %t.d/ir/main.ll
// CTOR: define {{.*}}4makeEv(
// CTOR: call {{.*}}@_ZN3lib5ShapeC{{[12]}}Eii(ptr {{.*}}, i32 {{[^,]*}}, i32 {{[^,]*}})
// VIRT: call {{.*}}@_ZNK3lib5Shape{{[0-9]+}}__kairo_erased_area_{{[0-9]+}}Ei(ptr {{.*}}, i32
