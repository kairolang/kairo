// A value in braces of a generic body that makes an object with a destructor to run: a
// method called on one, one given to a function, a string. The object ends with the
// statement around the braces, so the value is worked out in the type of the first
// declaration's field only, and the wider field of the specialization can have another
// number.

import std::io::println

class Held {
    pub var n: i32
    fn Held(self, n: i32) {
        self.n = n
    }

    fn count(self) -> i32 {
        return self.n
    }

    fn op finally (self) {
        println(f"end {self.n}")
    }
}

fn read(const h: Held) -> i32 {
    return h.n
}

fn length(const s: string) -> i32 {
    return s.size() as i32
}

fn next(n: i32) -> i32 {
    println(f"next {n}")
    return n
}

struct <T> Two { var v: T; var k: i32; var j: i32 }
struct <T> Two<*T> { var v: *T; var k: i64; var j: i32 }

fn <T> on(t: T, n: i32) -> Two<T> {
    return Two<T> { v: t, k: Held(n).count() + (if n > 3 => 2147483647 else => 1), j: next(n) }
}

fn <T> given(t: T, n: i32) -> Two<T> {
    return Two<T> { v: t, k: read(Held(n)) + (if n > 3 => 2147483647 else => 1), j: next(n) }
}

fn <T> text(t: T, n: i32) -> Two<T> {
    return Two<T> { v: t, k: length(f"{n}") + (if n > 3 => 2147483647 else => 1), j: next(n) }
}

fn main() -> i32 {
    var y: i32 = 3
    var a      = on(&y, 5)
    var b      = given(&y, 5)
    var c      = text(&y, 5)
    var d      = on(y, 5)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK:      :54:18: error [SC028E]: field 'k' of 'Two<*i32>' is a 'i64', and the braces work its value out in a 'i32', which can give another number; cast the value 'as i32' to take that one
// CHECK-NEXT: :41:27: note [I900N]: the braces are written here
// CHECK:      :55:18: error [SC028E]: field 'k' of 'Two<*i32>' is a 'i64', and the braces work its value out in a 'i32', which can give another number; cast the value 'as i32' to take that one
// CHECK-NEXT: :45:27: note [I900N]: the braces are written here
// CHECK:      :56:18: error [SC028E]: field 'k' of 'Two<*i32>' is a 'i64', and the braces work its value out in a 'i32', which can give another number; cast the value 'as i32' to take that one
// CHECK-NEXT: :49:27: note [I900N]: the braces are written here
// CHECK-NOT:  error
