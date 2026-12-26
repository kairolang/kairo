// A value in braces of a generic body that makes an object with a destructor to run: a
// method called on one, one given to a function, a string. The object ends with the
// statement, after the values of the other fields, and the value is worked out in the
// type of the specialization's field, as in braces on the concrete type.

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

struct AloneTwo { var k: i64; var j: i32 }
struct <T> Two { var v: T; var k: i32; var j: i32 }
struct <T> Two<*T> { var v: *T; var k: i64; var j: i32 }

fn on_alone(n: i32) -> AloneTwo {
    return AloneTwo { k: Held(n).count() + (if n > 3 => 2147483647 else => 1), j: next(n) }
}

fn <T> on(t: T, n: i32) -> Two<T> {
    return Two<T> { v: t, k: Held(n).count() + (if n > 3 => 2147483647 else => 1), j: next(n) }
}

fn given_alone(n: i32) -> AloneTwo {
    return AloneTwo { k: read(Held(n)) + (if n > 3 => 2147483647 else => 1), j: next(n) }
}

fn <T> given(t: T, n: i32) -> Two<T> {
    return Two<T> { v: t, k: read(Held(n)) + (if n > 3 => 2147483647 else => 1), j: next(n) }
}

fn text_alone(n: i32) -> AloneTwo {
    return AloneTwo { k: length(f"{n}") + (if n > 3 => 2147483647 else => 1), j: next(n) }
}

fn <T> text(t: T, n: i32) -> Two<T> {
    return Two<T> { v: t, k: length(f"{n}") + (if n > 3 => 2147483647 else => 1), j: next(n) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"on {on_alone(5).k}")
    println(f"on {on(&y, 5).k}")
    println(f"given {given_alone(5).k}")
    println(f"given {given(&y, 5).k}")
    println(f"text {text_alone(5).k}")
    println(f"text {text(&y, 5).k}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// XFAIL: *
// Waits on braces of a generic body that work a number out in the type the field has
// in the instance, and not in the type of the first declaration's field.
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      next 5
// OUT-NEXT: end 5
// OUT-NEXT: on 2147483652
// OUT-NEXT: next 5
// OUT-NEXT: end 5
// OUT-NEXT: on 2147483652
// OUT-NEXT: next 5
// OUT-NEXT: end 5
// OUT-NEXT: given 2147483652
// OUT-NEXT: next 5
// OUT-NEXT: end 5
// OUT-NEXT: given 2147483652
// OUT-NEXT: next 5
// OUT-NEXT: text 2147483648
// OUT-NEXT: next 5
// OUT-NEXT: text 2147483648
