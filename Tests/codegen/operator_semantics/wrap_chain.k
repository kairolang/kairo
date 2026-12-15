// A chain of wrapping `+ - *` on one integer type casts to the carrier once
// per operand and back once, and gives what the nested form gives: each step
// wraps at the type's own width. A step of another type or precedence keeps
// its own cast.

fn sum(a: i32, b: i32, c: i32, d: i32) -> i32 = a + b - c + d
fn grouped(a: i32, b: i32, c: i32) -> i32 = a - (b - c)
fn product(a: i32, b: i32, c: i32) -> i32 = a * b * c
fn mixed(a: i32, b: i32, c: i32) -> i32 = a * b + c
fn narrow(a: i8, b: i8, c: i8) -> i8 = a + b + c
fn wide(a: i64, b: i64, c: i64) -> i64 = a + b + c

fn main() -> i32 {
    if sum(2147483647, 1, 1, 5) != -2147483644 { return 1 }
    if grouped(1, 2, 3) != 2 { return 2 }
    if product(65536, 65536, 3) != 0 { return 3 }
    if product(46341, 46341, -1) != 2147479015 { return 4 }
    if mixed(2, 3, 4) != 10 { return 5 }
    if narrow(127, 1, -1) != 127 { return 6 }
    if narrow(100, 100, 100) != 44 { return 7 }
    if wide(9223372036854775807, 1, 1) != -9223372036854775807 { return 8 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe && %t.exe
// CXX-LABEL: CODEGEN C++: {{.*}}wrap_chain.k
// CXX: return static_cast<signed int>(static_cast<unsigned int>(a) + static_cast<unsigned int>(b) - static_cast<unsigned int>(c) + static_cast<unsigned int>(d));
// CXX: return static_cast<signed int>(static_cast<unsigned int>(a) - static_cast<unsigned int>({{.*}}static_cast<signed int>(static_cast<unsigned int>(b) - static_cast<unsigned int>(c)){{.*}}));
// CXX: return static_cast<signed int>(static_cast<unsigned int>(a) * static_cast<unsigned int>(b) * static_cast<unsigned int>(c));
// CXX: return static_cast<signed int>(static_cast<unsigned int>(static_cast<signed int>(static_cast<unsigned int>(a) * static_cast<unsigned int>(b))) + static_cast<unsigned int>(c));
// CXX: return static_cast<signed char>(static_cast<unsigned int>(a) + static_cast<unsigned int>(b) + static_cast<unsigned int>(c));
