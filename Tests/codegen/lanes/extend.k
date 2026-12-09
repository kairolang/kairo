// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
//
// Statics and methods are added to a lane type with `extend`, as to a
// primitive, through its spelling or an alias, and an interface is
// implemented the same way.

import std::io

type f32x4 = __builtin_f32x4

interface Summed {
    fn total(self) -> f32
}

extend f32x4 {
    pub fn splat(x: f32) -> f32x4 {
        return __builtin_simd_splat<f32x4>(x)
    }

    pub fn first(self) -> f32 {
        return self[0]
    }
}

extend __builtin_i32x4 {
    pub fn last(self) -> i32 {
        return self[3]
    }
}

extend __builtin_m32x4 {
    pub fn count(self) -> u64 {
        var n: u64 = 0
        var b = __builtin_simd_bitmask(self)
        while b != 0 {
            n += b & 1
            b >>= 1
        }

        return n
    }
}

extend __builtin_f32x4 impl Summed {
    fn total(self) -> f32 {
        return self[0] + self[1] + self[2] + self[3]
    }
}

fn <T impl Summed> sum_of(x: T) -> f32 {
    return x.total()
}

fn main() -> i32 {
    var v = f32x4::splat(2.5)
    var i: __builtin_i32x4 = [1, 2, 3, 4]
    var m = i > __builtin_simd_splat<__builtin_i32x4>(1)
    // CHECK: 2.5 4 3 10
    io::println(f"{v.first()} {i.last()} {m.count()} {sum_of(v)}")
    return 0
}

// REQUIRES: host-x86_64
