// f256 and f512 in an eval context: eval constants, an eval fn, an `eval if`
// condition and an array length compute their values at compile time with
// the same engine as run time, so each constant matches the same expression
// computed at run time bit for bit. sqrt at f512 included: its constant
// evaluation fits the backend's default step limit.

import std::io

eval A: f256 = 1.5
eval B: f256 = A * 3.0 + 0.25
eval C: f256 = B / 7.0 - A
eval F: f256 = A.fma(B, C)
eval R: f256 = 2.0f256.sqrt()
eval NEG: f256 = -A
eval ABS: f256 = NEG.abs()
eval LT: bool = A < B && !(B <= A) && A != B
eval I: i64 = B as i64
eval D: f64 = C as f64
eval K: i32 = 7
eval N: f256 = K as f256
eval W: f512 = B as f512
eval Q: f512 = 1.0f512 / 3.0
eval S: f512 = 2.0f512.sqrt()
eval NAR: f256 = W as f256

eval fn hyp(x: f256, y: f256) -> f256 {
    return (x * x + y * y).sqrt()
}

eval H: f256 = hyp(3.0, 4.0)

fn same(name: string, x: f256, y: f256) {
    if x.to_bits() == y.to_bits() {
        io::println(f"{name} ok")
    } else {
        io::println(f"{name} MISMATCH")
    }
}

fn same512(name: string, x: f512, y: f512) {
    if x.to_bits() == y.to_bits() {
        io::println(f"{name} ok")
    } else {
        io::println(f"{name} MISMATCH")
    }
}

// Run time: the same expressions on values the optimizer cannot see.
fn rt(v: f64) -> f256 {
    return v as f256
}

fn main() -> i32 {
    var a = rt(1.5)
    var b = a * 3.0 + 0.25
    var c = b / 7.0 - a
    same("arith", B, b)
    same("div", C, c)
    same("fma", F, a.fma(b, c))
    same("sqrt", R, rt(2.0).sqrt())
    same("neg", NEG, -a)
    same("abs", ABS, (-a).abs())
    same("from_int", N, rt(7.0))
    same("hyp", H, rt(5.0))
    same512("to_f512", W, b as f512)
    same512("div512", Q, (rt(1.0) as f512) / 3.0)
    same512("sqrt512", S, (rt(2.0) as f512).sqrt())
    same("narrow", NAR, (b as f512) as f256)
    if LT && I == b as i64 && D == c as f64 {
        io::println("cmp ok")
    }

    var arr: [i32; (B as i64)]
    io::println(f"len {arr.size()}")
    eval if H == 5.0 {
        io::println("eval if ok")
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: arith ok
// CHECK: div ok
// CHECK: fma ok
// CHECK: sqrt ok
// CHECK: neg ok
// CHECK: abs ok
// CHECK: from_int ok
// CHECK: hyp ok
// CHECK: to_f512 ok
// CHECK: div512 ok
// CHECK: sqrt512 ok
// CHECK: narrow ok
// CHECK: cmp ok
// CHECK: len 4
// CHECK: eval if ok
// CHECK-NOT: MISMATCH
