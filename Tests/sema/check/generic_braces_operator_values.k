// An operator over numbers one of which the narrower field of the specialization
// does not take is refused in braces of a generic body, as it is on a concrete
// type: a call's i64 as an arm, beside the arms and under a minus sign, and an
// untyped 300 for an i8.

fn large(n: i32) -> i64 {
    return 5000000000 + n as i64
}

struct Alone { var v: i32; var k: i32 }
struct <T> G { var v: T; var k: i64 }
struct <T> G<*T> { var v: *T; var k: i32 }

struct Tiny { var v: i32; var k: i8 }
struct <T> S { var v: T; var k: i32 }
struct <T> S<*T> { var v: *T; var k: i8 }

eval if defined!(CONCRETE) {
    fn <T> arm(t: T, q: i32) -> Alone {
        return Alone { v: 1, k: 1 + (if q == 9 => large(q) else => 2) }
    }

    fn <T> beside(t: T, q: i32) -> Alone {
        return Alone { v: 1, k: large(q) + (if q == 9 => 2 else => 3) }
    }

    fn <T> minus(t: T, q: i32) -> Alone {
        return Alone { v: 1, k: -(match q { case 9 => large(q) default => 2 }) }
    }

    fn <T> wide(t: T, q: i32) -> Tiny {
        return Tiny { v: 1, k: 1 + (if q == 9 => 300 else => 2) }
    }
} else {
    fn <T> arm(t: T, q: i32) -> G<T> {
        return G<T> { v: t, k: 1 + (if q == 9 => large(q) else => 2) }
    }

    fn <T> beside(t: T, q: i32) -> G<T> {
        return G<T> { v: t, k: large(q) + (if q == 9 => 2 else => 3) }
    }

    fn <T> minus(t: T, q: i32) -> G<T> {
        return G<T> { v: t, k: -(match q { case 9 => large(q) default => 2 }) }
    }

    fn <T> wide(t: T, q: i32) -> S<T> {
        return S<T> { v: t, k: 1 + (if q == 9 => 300 else => 2) }
    }
}

fn main() -> i32 {
    var y: i32 = 3
    arm(&y, 1)
    beside(&y, 1)
    minus(&y, 1)
    wide(&y, 1)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo %s -DCONCRETE -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=ALONE
// RUN: test ! -e %t.exe
// CHECK-NOT: error
// CHECK: k:54:5: error [SC028E]: field 'k' of 'G<*i32>' is a 'i32', and the braces give it a 'i64'
// CHECK-NOT: error
// CHECK: k:55:5: error [SC028E]: field 'k' of 'G<*i32>' is a 'i32', and the braces give it a 'i64'
// CHECK-NOT: error
// CHECK: k:56:5: error [SC028E]: field 'k' of 'G<*i32>' is a 'i32', and the braces give it a 'i64'
// CHECK-NOT: error
// CHECK: k:57:5: error [SC028E]: field 'k' of 'S<*i32>' is a 'i8', and the braces give it a 'i32'
// CHECK-NOT: error
// ALONE-NOT: error
// ALONE: k:20:{{[0-9]+}}: error [SC028E]: cannot convert 'i64' to 'i32'
// ALONE-NOT: error
// ALONE: k:24:{{[0-9]+}}: error [SC028E]: cannot convert 'i64' to 'i32'
// ALONE-NOT: error
// ALONE: k:28:{{[0-9]+}}: error [SC028E]: cannot convert 'i64' to 'i32'
// ALONE-NOT: error
// ALONE: k:32:{{[0-9]+}}: error [SC075E]: literal '300' does not fit in 'i8'
// ALONE-NOT: error
