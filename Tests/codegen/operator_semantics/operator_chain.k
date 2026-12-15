// A long chain of one operator that groups to the left is one flat expression
// and gives what the bracketed form gives: `&&` and `||` stop at the operand
// that decides, left to right, and a step of another operator keeps its own
// brackets.

var seen: i32 = 0

fn all(stop: i32) -> bool {
    seen = 0
    return tick(0, stop)
        && tick(1, stop)
        && tick(2, stop)
        && tick(3, stop)
        && tick(4, stop)
        && tick(5, stop)
        && tick(6, stop)
        && tick(7, stop)
        && tick(8, stop)
        && tick(9, stop)
        && tick(10, stop)
        && tick(11, stop)
        && tick(12, stop)
        && tick(13, stop)
        && tick(14, stop)
        && tick(15, stop)
        && tick(16, stop)
        && tick(17, stop)
        && tick(18, stop)
        && tick(19, stop)
}

fn any(stop: i32) -> bool {
    seen = 0
    return !tick(0, stop)
        || !tick(1, stop)
        || !tick(2, stop)
        || !tick(3, stop)
        || !tick(4, stop)
        || !tick(5, stop)
        || !tick(6, stop)
        || !tick(7, stop)
        || !tick(8, stop)
        || !tick(9, stop)
        || !tick(10, stop)
        || !tick(11, stop)
        || !tick(12, stop)
        || !tick(13, stop)
        || !tick(14, stop)
        || !tick(15, stop)
        || !tick(16, stop)
        || !tick(17, stop)
        || !tick(18, stop)
        || !tick(19, stop)
}

// true until `at` is `stop`; counts the calls, in order
fn tick(at: i32, stop: i32) -> bool {
    if seen != at {
        seen = 100
    }

    seen += 1
    return at != stop
}

fn mixed(a: bool, b: bool) -> bool {
    return b
        || b
        || b
        || b
        || b
        || b
        || b
        || b
        || b
        || b
        || a && b && a
        || b
        || b
        || b
        || b
        || b
        || b
        || b
        || b
        || b
}

fn bits(a: i8, b: i8, c: i8) -> i8 = a & b & c
fn order(a: u8, b: u8, c: u8) -> u8 = a ^ b | c ^ a
fn bytes(a: byte, b: byte, c: byte) -> byte = a | b | c
fn flips(a: bool, b: bool) -> bool {
    return a ^ b ^ a ^ b ^ a ^ b ^ a ^ b ^ a ^ b ^ a ^ b ^ a ^ b ^ a ^ b ^ a ^ b ^ a ^ b
}

fn rounded(a: f32, b: f32) -> f32 {
    return a + b + b + b + b + b + b + b + b + b + b + b + b + b + b + b + b + b + b + b
}

fn main() -> i32 {
    if !all(-1) || seen != 20 {
        return 1
    }

    if all(0) || seen != 1 {
        return 2
    }

    if all(7) || seen != 8 {
        return 3
    }

    if any(-1) || seen != 20 {
        return 4
    }

    if !any(0) || seen != 1 {
        return 5
    }

    if !any(19) || seen != 20 {
        return 6
    }

    if mixed(true, false) || !mixed(false, true) {
        return 7
    }

    if bits(-1, -2, -128) != -128 || bits(127, -1, 3) != 3 {
        return 8
    }

    if order(1, 2, 4) != 7 {
        return 9
    }

    if bytes(1 as byte, 2 as byte, 128 as byte) != 131 as byte {
        return 10
    }

    if flips(true, false) || flips(false, true) {
        return 11
    }

    // each step rounds: 2^24 + 1 is 2^24
    if rounded(16777216.0, 1.0) != 16777216.0 {
        return 12
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe && %t.exe
// CXX-LABEL: CODEGEN C++: {{.*}}operator_chain.k
// CXX: return{{ ?}}({{ ?}}::operator_chain::tick(0, stop) && ::operator_chain::tick(1, stop) &&{{.*}}&& ::operator_chain::tick(18, stop) && ::operator_chain::tick(19, stop));
// CXX: return{{ ?}}(b || b || {{.*}}|| b ||{{ ?}}((a && b) && a) || b ||{{.*}}|| b || b);
// CXX: return static_cast<signed char>((a) &{{ ?}}(b) &{{ ?}}(c));
// CXX: return static_cast<unsigned char>((static_cast<unsigned char>((a) ^{{ ?}}(b))) |{{ ?}}(static_cast<unsigned char>((c) ^{{ ?}}(a))));
// CXX: return static_cast<{{.*}}Byte>(static_cast<unsigned int>(a) | static_cast<unsigned int>(b) | static_cast<unsigned int>(c));
