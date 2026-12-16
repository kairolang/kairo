import std::io

fn main() -> i32 {
    io::println(f"{f256::NAN.is_nan()} {f128::NAN.is_nan()} {1.5f256.is_nan()} {F8E4M3::from_bits(0x38).bits}")
    io::println("n=" f"{f512::NAN.is_nan()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// The wide floats (f256, f128, f512, F8E4M3) are named only inside f-string
// holes here, one of them (f512) in the second literal of an adjacent pair.
// An f-string is one token whose holes the dependency scan reads as it
// reads any other token, so each name imports its class file as a name
// written outside a string does: the methods bind and the program runs.
// RUN: { %kairo %s --type-check-only --print-imports 2>&1 || true; } | %FileCheck %s --check-prefix=IMP --implicit-check-not="error ["
// IMP: -- overlays:
// IMP-NEXT: fid 0: {{[0-9]+}} overlay key(s)
// IMP-NEXT: <prelude> import builtin::* (src=fid
// IMP-NEXT: <prelude> import builtin::* (src=fid
// IMP-NEXT: <prelude> import builtin::* (src=fid
// IMP-NEXT: <prelude> import builtin::* (src=fid
// IMP-NEXT: <prelude> import builtin::* (src=fid
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT:      true true false 56
// OUT-NEXT: n=true
