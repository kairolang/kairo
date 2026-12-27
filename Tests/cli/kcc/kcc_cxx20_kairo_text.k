// A Kairo file in a C++20 build says nothing about the C++ standard: the loop
// below runs code of the builtin library that uses C++23. With -Werror, or C138
// made an error, it still compiles. A C++ header the file imports is the
// project's own and keeps the warning

fn total(const xs: [f64]) -> f64 {
    var sum = 0.0
    for x in xs {
        sum += x
    }

    return sum
}

fn main() -> i32 {
    return if (total([1.0, 2.0]) == 3.0) => (0) else => 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc
// RUN: %kcc -std=gnu++20 -Werror -c %s -o %t.o > %t.txt 2>&1
// RUN: test ! -s %t.txt
// RUN: %kcc -std=c++20 -Xkairo --error=C138 -c %s -o %t.o > %t.deny.txt 2>&1
// RUN: test ! -s %t.deny.txt
// RUN: %kcc -std=c++20 -c %S/inputs/later_standard/uses.k -o %t.uses.o 2>&1 | %FileCheck %s
// CHECK: later.hh:3:{{[0-9]+}}: warning [C138W]: consteval if is a C++23 extension
// CHECK-NOT: C138
// RUN: not %kcc -std=c++20 -Werror -c %S/inputs/later_standard/uses.k -o %t.uses.o 2>&1 | %FileCheck %s --check-prefix=ERR
// ERR: later.hh:3:{{[0-9]+}}: error [C138E]: consteval if is a C++23 extension
