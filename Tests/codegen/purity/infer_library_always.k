// The library compiles in one fixed mode: its functions are inferred const
// or pure whatever -finfer-purity says. The flag only reaches the user's
// own functions.

fn sq(x: i32) -> i32 { return x * x }

fn main() -> i32 {
    var s = "abc"
    return sq(s.size() as i32) - 9
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -fno-infer-purity --print-ir 2>&1 || true; } | %FileCheck %s --check-prefix=OFF
// OFF: __attribute{{(__)?}}((const)) unsigned char FmtBuf::conv_(
// OFF-NOT: ((const)) signed int sq(

// RUN: { %kairo %s -finfer-purity --print-ir 2>&1 || true; } | %FileCheck %s --check-prefix=ON
// ON: __attribute{{(__)?}}((const)) unsigned char FmtBuf::conv_(
// ON: __attribute{{(__)?}}((const)) signed int sq(
