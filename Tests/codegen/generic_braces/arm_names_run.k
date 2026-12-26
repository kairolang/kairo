// What a value calls on an object of a generic class it makes, a generic method, a
// nested class and a static method among them, is found in the type the field has in
// the instance, as in braces on the concrete type.

import std::io::println

struct Alone { var k: i64 }
struct <T> Pick { var v: T; var k: i32 }
struct <T> Pick<*T> { var v: *T; var k: i64 }

interface Order {
    fn op < (const self, const o: Self) -> bool
}

fn <T> same(t: T) -> T {
    return t
}

fn <T impl Order> larger(a: T, b: T) -> T {
    return if a < b => b else => a
}

class <T> Made {
    pub var v: T

    pub class In {
        pub var w: T

        pub fn In(self, w: T) {
            self.w = w
        }

        pub fn get(const self) -> T {
            return self.w
        }
    }

    pub fn Made(self, t: T) {
        self.v = t
    }

    pub fn get(const self) -> T {
        return self.v
    }

    pub fn with(const self, o: T) -> T {
        return o
    }

    pub fn <U> other(const self, u: U) -> U {
        return u
    }

    pub fn inner(const self) -> Self::In {
        return Self::In(self.v)
    }

    pub static fn <U> zero(u: U) -> U {
        return u
    }
}

fn made_alone(n: i32) -> Alone {
    return Alone { k: Made(3).get() + (if n > 3 => 2147483647 else => 1) }
}

fn <T> made(t: T, n: i32) -> Pick<T> {
    return Pick<T> { v: t, k: Made(3).get() + (if n > 3 => 2147483647 else => 1) }
}

fn method_alone(n: i32) -> Alone {
    return Alone { k: Made(3).with(same(4)) + (if n > 3 => 2147483647 else => 1) }
}

fn <T> method(t: T, n: i32) -> Pick<T> {
    return Pick<T> { v: t, k: Made(3).with(same(4)) + (if n > 3 => 2147483647 else => 1) }
}

fn generic_alone(n: i32) -> Alone {
    return Alone { k: Made(3).other<i32>(n) + same(3) + (if n > 3 => 2147483647 else => 1) }
}

fn <T> generic(t: T, n: i32) -> Pick<T> {
    return Pick<T> { v: t, k: Made(3).other<i32>(n) + same(3) + (if n > 3 => 2147483647 else => 1) }
}

fn nested_alone(n: i32) -> Alone {
    return Alone { k: Made(3).inner().get() + (if n > 3 => 2147483647 else => 1) }
}

fn <T> nested(t: T, n: i32) -> Pick<T> {
    return Pick<T> { v: t, k: Made(3).inner().get() + (if n > 3 => 2147483647 else => 1) }
}

fn owned_alone(n: i32) -> Alone {
    return Alone { k: Made<u8>::zero(same(3)) + (if n > 3 => 2147483647 else => 1) }
}

fn <T> owned(t: T, n: i32) -> Pick<T> {
    return Pick<T> { v: t, k: Made<u8>::zero(same(3)) + (if n > 3 => 2147483647 else => 1) }
}

fn witness_alone(n: i32) -> Alone {
    return Alone { k: larger(3, 4) + (if n > 3 => 2147483647 else => 1) }
}

fn <T> witness(t: T, n: i32) -> Pick<T> {
    return Pick<T> { v: t, k: larger(3, 4) + (if n > 3 => 2147483647 else => 1) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"made {made_alone(5).k} {made(&y, 5).k} {made(y, 1).k}")
    println(f"method {method_alone(5).k} {method(&y, 5).k} {method(y, 1).k}")
    println(f"generic {generic_alone(5).k} {generic(&y, 5).k} {generic(y, 1).k}")
    println(f"nested {nested_alone(5).k} {nested(&y, 5).k} {nested(y, 1).k}")
    println(f"owned {owned_alone(5).k} {owned(&y, 5).k} {owned(y, 1).k}")
    println(
        f"witness {witness_alone(5).k} {witness(&y, 5).k} {witness(y, 1).k}",
    )

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      made 2147483650 2147483650 4
// OUT-NEXT: method 2147483651 2147483651 5
// OUT-NEXT: generic 2147483655 2147483655 5
// OUT-NEXT: nested 2147483650 2147483650 4
// OUT-NEXT: owned 2147483650 2147483650 4
// OUT-NEXT: witness 2147483651 2147483651 5
