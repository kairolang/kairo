// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
//
// A method called on one lane (`v[k].m()`) gets the lane's value, as a
// method on any other value does: a lane has no address, so the receiver
// is a copy of it. Variable and constant indices, a mask lane, a lane of
// a field and a const receiver.

import std::io

extend f32 {
    pub fn twice(const self) -> f32 {
        return self * 2.0
    }

    pub fn plus(const self, d: f32) -> f32 {
        return self + d
    }
}

extend i32 {
    pub fn neg(const self) -> i32 {
        return -self
    }
}

extend bool {
    pub fn flip(const self) -> bool {
        return !self
    }
}

struct Holder {
    var v: __builtin_i32x4
}

fn main() -> i32 {
    var a: __builtin_f32x4 = [1.0, 2.0, 3.0, 4.0]
    var k: usize           = 1

    // CHECK: variable 4
    io::println(f"variable {a[k].twice()}")

    // CHECK: constant 8
    io::println(f"constant {a[3].twice()}")

    // CHECK: const 3.5
    io::println(f"const {a[k + 1].plus(0.5)}")

    var m = a > __builtin_simd_splat<__builtin_f32x4>(2.5)

    // CHECK: mask true false
    io::println(f"mask {m[k].flip()} {m[3].flip()}")

    var h = Holder { v: [5, 6, 7, 8] }

    // CHECK: field -7
    io::println(f"field {h.v[k + 1].neg()}")

    // CHECK: unchanged 2
    io::println(f"unchanged {a[k]}")
    return 0
}
