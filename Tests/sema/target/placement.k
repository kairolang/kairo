// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// Where `@target` stands: free functions, methods, static methods,
// `inline` and generic functions, and a bodiless prototype of an imported
// function. Refused (SC143E) wherever the function is entered with no call
// the programmer could mark `unsafe`: `main`, an `eval fn`, an `async`
// function, a generator, a virtual method or an override, a method that
// implements an interface requirement, and the handler functions; and on
// anything that is not a function.

@target("avx2")
pub fn free_fn() { }

@target("avx2")
pub inline fn inl() { }

@target("avx2")
pub fn <T> generic(x: T) -> T { return x }

ffi "c" {
    @target("avx2")
    fn c_kernel(n: i32) -> i32
}

class Box {
    var n: i32 = 0

    fn Box(self) { }

    @target("avx2")
    fn method(self) -> i32 { return self.n }

    @target("avx2")
    static fn make() -> i32 { return 1 }
}

// CHECK: placement.k:[[@LINE+2]]:1: error [SC143E]: '@target' cannot be on an 'eval fn'
// CHECK: placement.k:[[@LINE+2]]:1: note [I900N]: it is entered with no call that could check the CPU
@target("avx2")
eval fn twice(x: i32) -> i32 { return x * 2 }

// CHECK: placement.k:[[@LINE+1]]:1: error [SC143E]: '@target' cannot be on an 'async' function
@target("avx2")
fn later() async -> i32 { return 1 }

// CHECK: placement.k:[[@LINE+1]]:1: error [SC143E]: '@target' cannot be on a generator
@target("avx2")
fn gen() -> yield i32 { yield 1 }

class Base {
    fn Base(self) { }

    // CHECK: placement.k:[[@LINE+1]]:5: error [SC143E]: '@target' cannot be on a virtual method or an override
    @target("avx2")
    virtual fn tick(self) -> i32 { return 1 }
}

class Derived derives Base {
    fn Derived(self) { }

    // CHECK: placement.k:[[@LINE+1]]:5: error [SC143E]: '@target' cannot be on a virtual method or an override
    @target("avx2")
    override fn tick(self) -> i32 { return 2 }
}

interface Shape {
    fn area(const self) -> i32
}

class Square impl Shape {
    var side: i32 = 1

    fn Square(self) { }

    // CHECK: placement.k:[[@LINE+1]]:5: error [SC143E]: '@target' cannot be on a method that implements an interface requirement
    @target("avx2")
    fn area(const self) -> i32 { return self.side * self.side }
}

// CHECK: placement.k:[[@LINE+1]]:1: error [SC143E]: '@target' cannot be on a '@handler(crash)' function
@target("avx2")
@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! { while true { } }

// CHECK: placement.k:[[@LINE+1]]:1: error [SC143E]: '@target' applies only to a function
@target("avx2")
var global: i32 = 0

// CHECK: placement.k:[[@LINE+1]]:1: error [SC143E]: '@target' applies only to a function
@target("avx2")
struct Plain {
    var x: i32
}

// CHECK: placement.k:[[@LINE+1]]:1: error [SC143E]: '@target' cannot be on 'main'
@target("avx2")
fn main() -> i32 { return 0 }
