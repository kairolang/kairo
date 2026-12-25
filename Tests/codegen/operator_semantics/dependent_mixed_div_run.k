// A division in a duck `<T: type>` body whose other operand has a type of its
// own (a literal, a concrete parameter) follows the rules of `/` as one of
// two T values does: `MIN / -1` wraps, `MIN % -1` is 0, a zero divisor
// crashes, and a float instance divides as a float.

import std::io::println

@no_inline
fn <T: type> over(k: i32, b: T) -> T {
    return k / b
}

@no_inline
fn <T: type> under(a: T, k: i32) -> T {
    return a / k
}

@no_inline
fn <T: type> rest(a: T, k: i32) -> T {
    return a % k
}

@no_inline
fn <T: type> under_eq(a: T, k: i32) -> T {
    var x = a
    x /= k
    return x
}

@no_inline
fn <T: type> rest_eq(a: T, k: i32) -> T {
    var x = a
    x %= k
    return x
}

@no_inline
fn <T: type> over_eq(k: i32, b: T) -> i32 {
    var x = k
    x /= b
    return x
}

fn main(argc: i32) -> i32 {
    var m = -argc
    println(
        f"{over(i32::MIN, m) == i32::MIN} {under(i32::MIN, m) == i32::MIN} {rest(i32::MIN, m)}",
    )

    println(
        f"{under_eq(i32::MIN, m) == i32::MIN} {rest_eq(i32::MIN, m)} {over_eq(i32::MIN, m) == i32::MIN}",
    )

    println(
        f"{over(7, 2i64)} {under(-7i64, 2)} {rest(-7i64, 4)} {under_eq(9i64, 2)} {over_eq(9, 2i64)}",
    )

    println(f"{over(1, 4.0)} {under(1.0, 4)} {under_eq(1.0, 4)}")
    if argc == 2 {
        over(1, argc - 2)
    }

    if argc == 3 {
        under(1, argc - 3)
    }

    if argc == 4 {
        rest(1, argc - 4)
    }

    if argc == 5 {
        under_eq(1, argc - 5)
    }

    if argc == 6 {
        over_eq(1, argc - 6)
    }

    println("end")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo -fduck-generics %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %t.exe 1 > %t.out 2>&1; test $? -eq 134
// RUN: %FileCheck %s --input-file=%t.out --check-prefix=ZERO
// RUN: %kairo -fduck-generics %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// RUN: %t.o2.exe 1 > %t.o2a.out 2>&1; test $? -eq 134
// RUN: %FileCheck %s --input-file=%t.o2a.out --check-prefix=ZERO
// RUN: %t.o2.exe 1 2 > %t.o2b.out 2>&1; test $? -eq 134
// RUN: %FileCheck %s --input-file=%t.o2b.out --check-prefix=ZERO
// RUN: %t.o2.exe 1 2 3 > %t.o2c.out 2>&1; test $? -eq 134
// RUN: %FileCheck %s --input-file=%t.o2c.out --check-prefix=ZERO
// RUN: %t.o2.exe 1 2 3 4 > %t.o2d.out 2>&1; test $? -eq 134
// RUN: %FileCheck %s --input-file=%t.o2d.out --check-prefix=ZERO
// RUN: %t.o2.exe 1 2 3 4 5 > %t.o2e.out 2>&1; test $? -eq 134
// RUN: %FileCheck %s --input-file=%t.o2e.out --check-prefix=ZERO
// CHECK:      true true 0
// CHECK-NEXT: true 0 true
// CHECK-NEXT: 3 -3 -3 4 4
// CHECK-NEXT: 0.25 0.25 0.25
// CHECK-NEXT: end
// ZERO-NOT: end
// ZERO: kairo: division by zero
