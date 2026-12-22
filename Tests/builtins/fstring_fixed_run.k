// The 'f' format type: fixed notation, never an exponent. With a precision, that many digits after the point, every
// one exact and the last rounded to even; with none, the shortest digits that read back, and a whole number has no
// point, as with no spec.

import std::io::println

fn main() -> i32 {
    var v:    f64 = 3.5
    var tiny: f64 = 0.00000004
    var x:    f32 = 0.1
    var zero: f64 = 0.0
    var inf       = 1.0 / zero
    var nan       = zero / zero

    // CHECK: places [3.500] [4] [0.12] [10.000] [0.10000000149011611938]
    println(
        f"places [{v:.3f}] [{v:.0f}] [{0.125:.2f}] [{9.9996:.3f}] [{x:.20f}]",
    )

    // CHECK-NEXT: shortest [3.5] [3] [0.00000004] [0.1] [100000000000000000000000] [-0]
    println(
        f"shortest [{v:f}] [{3.0:f}] [{tiny:f}] [{x:f}] [{1e23:f}] [{-zero:f}]",
    )

    // CHECK-NEXT: layout [    3.50] [3.50****] [+0003.50] [-0003.50] [ +3.5] [n=3.500]
    println(
        f"layout [{v:8.2f}] [{v:*<8.2f}] [{v:+08.2f}] [{-v:08.2f}] [{v:>+5f}] [{"n="}{v:.3f}]",
    )

    // CHECK-NEXT: words [inf] [-inf] [   nan] [  +inf]
    println(f"words [{inf:.3f}] [{-inf:f}] [{nan:06.1f}] [{inf:+06f}]")

    // CHECK-NEXT: large 301 10000000000000000525047602552044
    var big = f"{1e300:.0f}"
    println(f"large {big.size()} {big:.32}")

    var half:  f16             = 2.5
    var brain: bf16            = 256.0
    var lanes: __builtin_f32x4 = [1.0, 2.5, -0.5, 100.0]
    // CHECK-NEXT: kinds [2] [256.0] {{\[}}[1.0, 2.5, -0.5, 100.0]]
    println(f"kinds [{half:.0f}] [{brain:.1f}] [{lanes:.1f}]")

    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --strict-whitespace
