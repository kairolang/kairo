// A bare-metal x86-64 image under --kernel-mode computes with f32 and f64 in
// integer registers: its runtime compiles compiler-rt's soft-float helpers
// (arithmetic, comparison, the conversions), so the link finds every one the
// code calls, the runtime's own C included.

pub struct Pair {
    pub var a: f64
    pub var b: f32
}

pub fn half(x: f64) -> f64 {
    return x / 2.0
}

pub fn pair(a: f64) -> Pair {
    return Pair { a: a * 3.0, b: (a as f32) - 0.5 }
}

fn main() -> i32 {
    var p = pair(half(7.5))
    var n = (p.b as i32) + ((p.a as i64) as i32)
    return if (3.75 < p.a && n == 14 && (p.a as f32).sqrt() > 3.0) => (0) else => 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.bare
// RUN: %kairo %s --target=x86_64-unknown-none-elf --kernel-mode -o %t.bare --cache-dir %t.d
// RUN: test -s %t.bare
