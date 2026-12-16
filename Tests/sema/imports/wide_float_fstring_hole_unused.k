import std::io

fn main() -> i32 {
    var n = 2
    io::println(f"{n} {n + 1} {"a"}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// An f-string with no wide float in its holes does not pull in the f256 /
// f512 classes or the softfloat engine under them: the hole scan reads the
// same names the rest of the file is read for, and no more.
// RUN: { %kairo %s --type-check-only --print-imports 2>&1 || true; } | %FileCheck %s --check-prefix=IMP
// IMP: -- imports:
// IMP-NOT: f256_t
// IMP-NOT: f512_t
// IMP-NOT: f128_ext
// IMP-NOT: Float8
// IMP-NOT: softfloat
// RUN: %kairo %s --type-check-only
