// Outside a function body an `eval if` condition must fold before names are
// resolved. An integer literal wider than 128 bits does not fold, the same
// as a u128 value of 2^64 or more: SC230E, never a branch chosen from the
// literal's low bits (2^128 and 2^200 + 5 are neither 0 nor 5).

eval if 340282366920938463463374607431768211456u256 == 0u256 {
    fn zero() -> i32 {
        return 7
    }
}

eval if 1606938044258990275541962092341162602522202993782792835301381u256 == 5u256 {
    fn five() -> i32 {
        return 7
    }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s
// CHECK: eval_if_wide_literal.k:6:9: error [SC230E]:
// CHECK: eval_if_wide_literal.k:12:9: error [SC230E]:
