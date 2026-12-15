// `+ - * /`, `sqrt`, `fma` and an integer's cast to a float round once, to the
// type, on a target whose only float unit is x87: an i686 CPU older than the
// pentium 4, and --kernel-mode. x87 computes with a 64-bit significand, so its
// own result is rounded twice when stored and compares unequal to the stored
// value before that. The two lines are the bits an SSE2 build computes, which
// the first run pins.

import std::io

class Mix {
    var seed: u64 = 88172645463325252
    var hash: u64 = 14695981039346656037

    fn next(self) -> u64 {
        self.seed ^= self.seed << 13
        self.seed ^= self.seed >> 7
        self.seed ^= self.seed << 17
        return self.seed
    }

    fn add(self, v: u64) {
        self.hash = (self.hash ^ v) * 1099511628211
    }
}

fn doubles(m: *Mix, n: i32) {
    for var i = 0; i < n; ++i {
        var p   = m->next()
        var q   = (m->next() as i64) >> 7
        var x   = p as f64
        var y   = q as f64
        var add = x + y
        var sub = x - y
        var mul = x * y
        var div = x / y
        m->add(add.to_bits())
        m->add(sub.to_bits())
        m->add(mul.to_bits())
        m->add(div.to_bits())
        m->add(x.sqrt().to_bits())
        m->add(x.fma(y, div).to_bits())
        var acc = div
        acc += mul
        acc *= div
        acc -= y
        acc /= x
        m->add(acc.to_bits())
        // a fresh result against the stored one
        m->add(
            if (x * y == mul && x / y == div && p as f64 == x && q as f64 == y) => 1u64
            else => 0u64,
        )
    }
}

fn singles(m: *Mix, n: i32) {
    for var i = 0; i < n; ++i {
        var p   = (m->next() >> 32) as u32
        var q   = (m->next() >> 33) as i32
        var x   = p as f32
        var y   = q as f32
        var add = x + y
        var sub = x - y
        var mul = x * y
        var div = x / y
        m->add(add.to_bits())
        m->add(sub.to_bits())
        m->add(mul.to_bits())
        m->add(div.to_bits())
        m->add(x.sqrt().to_bits())
        m->add(x.fma(y, div).to_bits())
        m->add(
            if (x * y == mul && x / y == div && p as f32 == x && q as f32 == y) => 1u64
            else => 0u64,
        )
    }
}

fn main() -> i32 {
    var d = Mix()
    doubles(&d, 20000)
    io::println(f"f64 {d.hash}")
    var s = Mix()
    singles(&s, 20000)
    io::println(f"f32 {s.hash}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, sysroot-x86_64-linux-musl, run-x86_64-linux-musl
// REQUIRES: sysroot-i686-linux-musl, run-i686-linux-musl
// RUN: rm -rf %t.d %t.sse2 %t.o0 %t.o2 %t.kern
// RUN: %kairo %s --target=x86_64-linux-musl -o %t.sse2 --cache-dir %t.d
// RUN: %t.sse2 | %FileCheck %s
// RUN: %kairo %s --target=i686-linux-musl --mcpu=pentium -o %t.o0 --cache-dir %t.d
// RUN: %t.o0 | %FileCheck %s
// RUN: %kairo %s --target=i686-linux-musl --mcpu=pentium -O2 -o %t.o2 --cache-dir %t.d
// RUN: %t.o2 | %FileCheck %s
// RUN: %kairo %s --target=i686-linux-musl --kernel-mode -o %t.kern --cache-dir %t.d
// RUN: %t.kern | %FileCheck %s
// CHECK: f64 7257834105520487887
// CHECK: f32 8851845995867477541
