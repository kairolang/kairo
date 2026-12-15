// `f16 as bf16` and `bf16 as f16` convert through f32 and round once, to
// nearest even. 1 + 2^-8 is the tie between two bf16 values and goes to the
// even one; a bit more is past the tie. A bf16 beyond f16's range is
// infinity and one below its smallest subnormal is zero.

import std::io::println

fn h(x: f32) -> f16 {
    return x as f16
}

fn b(x: f32) -> bf16 {
    return x as bf16
}

fn main() -> i32 {
    var bad = 0

    // f16 -> bf16
    var tie  = h(1.00390625)   // 1 + 2^-8
    var over = h(1.0048828125) // 1 + 2^-8 + 2^-10
    var odd  = h(1.01171875)   // 1 + 2^-7 + 2^-8, tie to the even neighbour
    if ((tie as bf16) as f32) != 1.0 {
        println("f16 -> bf16 tie")
        bad += 1
    }

    if ((over as bf16) as f32) != 1.0078125 {
        println("f16 -> bf16 above tie")
        bad += 1
    }

    if ((odd as bf16) as f32) != 1.015625 {
        println("f16 -> bf16 odd tie")
        bad += 1
    }

    if ((h(-3.5) as bf16) as f32) != -3.5 {
        println("f16 -> bf16 exact")
        bad += 1
    }

    // bf16 -> f16
    if ((b(1.0078125) as f16) as f32) != 1.0078125 {
        println("bf16 -> f16 exact")
        bad += 1
    }

    if ((b(65536.0) as f16) as f32) <= 65504.0 {
        println("bf16 -> f16 overflow")
        bad += 1
    }

    if ((b(0.00000095367431640625) as f16) as f32) != 0.00000095367431640625 {
        println("bf16 -> f16 subnormal")
        bad += 1
    }

    if ((b(0.000000000931322574615479) as f16) as f32) != 0.0 {
        println("bf16 -> f16 underflow")
        bad += 1
    }

    // a nullable target converts the inner value
    var n = (h(1.00390625) as bf16?) ?? b(9.0)
    if (n as f32) != 1.0 {
        println("f16 -> bf16?")
        bad += 1
    }

    println(f"checked {bad}")
    return bad
}

// RUN: rm -f %t.exe
// RUN: %kairo %s -A SC031W -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: checked 0
