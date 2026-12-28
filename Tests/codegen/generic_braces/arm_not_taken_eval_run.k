// A value whose field has another type in a specialization is refused for no instance
// that does not take that type: a compile-time function that has no `i64` form is
// called for an `i32` field alone.

import std::io::println

struct <T> Pick { var v: T; var k: i32 }
struct <T> Pick<*T> { var v: *T; var k: i64 }

eval fn <T> small(t: T) -> T {
    eval if sizeof T == 8 {
        compile_error!("four bytes at the most")
    }

    return t
}

fn <T> build(t: T, n: i32) -> Pick<T> {
    return Pick<T> { v: t, k: small(3) + (if n > 3 => 2147483647 else => 1) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"{build(y, 1).k} {build(true, 1).k}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT: 4 4
