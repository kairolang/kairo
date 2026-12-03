// An `eval if` inside a function body that compares an integer literal
// wider than 128 bits: the literal does not fold (its value has no 128-bit
// form), so the branch is the runtime comparison's. 2^128 and 2^200 + 5
// are neither 0 nor 5.

fn zero() -> i32 {
    eval if 340282366920938463463374607431768211456u256 == 0u256 {
        return 7
    }

    return 1
}

fn five() -> i32 {
    eval if 1606938044258990275541962092341162602522202993782792835301381u256 == 5u256 {
        return 7
    }

    return 2
}

fn main() -> i32 {
    if zero() != 1 {
        return 10
    }

    if five() != 2 {
        return 11
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
