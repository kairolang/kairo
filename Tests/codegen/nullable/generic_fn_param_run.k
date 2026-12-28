// A parameter `(fn(..) -> T)?` whose `T` the call writes, or the receiver
// fixes, takes what the same parameter without `T` takes: a function's name,
// a closure with no capture, an `unsafe fn` value, a `fn` value, a capturing
// closure, a nullable `fn` variable and `null`.

// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s

import std::io::println

fn twice(x: i32) -> i32 {
    return x * 2
}

fn five(x: i32) -> i32 {
    return x + 5
}

fn even(x: i32) -> bool {
    return x % 2 == 0
}

fn <T> run(f: (fn(i32) -> T)?, x: i32, d: T) -> T {
    if f? {
        return f(x)
    }

    return d
}

fn <T> in_param(f: (fn(T) -> i32)?, x: T) -> i32 {
    if f? {
        return f(x)
    }

    return 0
}

fn <T> raw(f: (unsafe fn(i32) -> T)?, x: i32, d: T) -> T {
    if f? {
        return f(x)
    }

    return d
}

fn <T> whole(f: T?) -> bool {
    return f?
}

class <T> Holder {
    pub var got: i32 = 0

    fn Holder(self) { }

    fn Holder(self, f: (fn(i32) -> T)?) {
        if f? {
            self.got = 1
        }
    }

    fn call(self, f: (fn(i32) -> T)?, d: T) -> T {
        if f? {
            return f(4)
        }

        return d
    }
}

fn main() -> i32 {
    var k                 = 40
    var v: fn(i32) -> i32 = five
    var n: (fn(i32) -> i32)? = five
    var u: unsafe fn(i32) -> i32 = five

    // CHECK: name 8
    println(f"name {run<i32>(twice, 4, 0)}")
    // CHECK: closure 7
    println(f"closure {run<i32>(fn (x: i32) -> i32 { return x + 3 }, 4, 0)}")
    // CHECK: capture 44
    println(f"capture {run<i32>(fn (x: i32)|k| -> i32 { return x + k }, 4, 0)}")
    // CHECK: value 9
    println(f"value {run<i32>(v, 4, 0)}")
    // CHECK: unsafe 9
    println(f"unsafe {run<i32>(u, 4, 0)}")
    // CHECK: nullable 9
    println(f"nullable {run<i32>(n, 4, 0)}")
    // CHECK: inferred 9
    println(f"inferred {run(n, 4, 0)}")
    // CHECK: null -1
    println(f"null {run<i32>(null, 4, -1)}")
    // CHECK: param 8
    println(f"param {in_param<i32>(twice, 4)}")
    // CHECK: raw 8
    println(f"raw {raw<i32>(twice, 4, 0)}")
    // CHECK: predicate true
    println(f"predicate {run<bool>(even, 4, false)}")
    // CHECK: whole true true
    println(
        f"whole {whole<fn(i32) -> i32>(twice)} {whole<unsafe fn(i32) -> i32>(twice)}",
    )

    var h = Holder<i32>()
    // CHECK: method 8
    println(f"method {h.call(twice, 0)}")
    // CHECK: ctor 1
    println(f"ctor {Holder<i32>(twice).got}")
    return 0
}
