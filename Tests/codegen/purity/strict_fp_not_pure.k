// Under --fp-model=strict the rounding mode and the exception flags are
// observable, so float arithmetic reads and writes state no argument shows. No
// function is then passed on as const or pure: with the attribute, -O2 merged
// two divisions made under different rounding modes and dropped one whose only
// effect is the divide-by-zero flag. Under the default model the function is
// const.
ffi "c" import "fenv.h"

import std::io

// The x86 encodings (FE_UPWARD, FE_DOWNWARD, FE_TONEAREST, FE_DIVBYZERO,
// FE_ALL_EXCEPT), which musl's and glibc's fenv.h share.
eval UPWARD:      i32 = 0x800
eval DOWNWARD:    i32 = 0x400
eval NEAREST:     i32 = 0
eval DIV_BY_ZERO: i32 = 4
eval ALL_EXCEPT:  i32 = 0x3d

@no_inline fn quotient(a: f64, b: f64) -> f64 {
    return a / b
}

static one: f64 = 1.0

fn main() -> i32 {
    var a = one
    fesetround(UPWARD)
    var up = quotient(a, 3.0)
    fesetround(DOWNWARD)
    var down = quotient(a, 3.0)
    fesetround(NEAREST)
    io::println(f"rounded apart: {up > down}")

    feclearexcept(ALL_EXCEPT)
    var unused = quotient(a, 0.0)
    io::println(f"divide by zero: {fetestexcept(DIV_BY_ZERO) != 0}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -finfer-purity --target=x86_64-linux-musl --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=PRECISE
// PRECISE: ((const)) double quotient(
// RUN: { %kairo %s -finfer-purity --target=x86_64-linux-musl --fp-model=strict --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=STRICT --implicit-check-not="((const))" --implicit-check-not="((pure))"
// STRICT: double quotient(

// REQUIRES: clang, host-linux, host-x86_64
// RUN: rm -rf %t.d %t.o0.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity --fp-model=strict -O0 -o %t.o0.exe --cache-dir %t.d/o0
// RUN: %t.o0.exe | %FileCheck %s --check-prefix=OUT
// RUN: %kairo %s -finfer-purity --fp-model=strict -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s --check-prefix=OUT
// OUT:      rounded apart: true
// OUT-NEXT: divide by zero: true
