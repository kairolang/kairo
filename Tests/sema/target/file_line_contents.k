// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// What a file with the target line cannot declare: each
// is entered with no call that could check the CPU. A constant global, an
// `eval fn` and a function with its own `@target` are fine.

@set_file_target("avx2,fma")

var counted: i32 = 3
eval fn twice(x: i32) -> i32 { return x * 2 }

@target("avx512f")
fn wider() { }

fn compute() -> i32 { return 4 }

// CHECK: file_line_contents.k:[[@LINE+3]]:1: error [SC431E]: a global with a run-time initializer cannot be declared in a file with '@set_file_target'
// CHECK: file_line_contents.k:7:1: note [I900N]: every function of this file is built with 'avx2,fma'
// CHECK: file_line_contents.k:[[@LINE+1]]:1: note [I900N]: it is entered with no call that could check the CPU
var runtime: i32 = compute()

// CHECK: file_line_contents.k:[[@LINE+1]]:1: error [SC431E]: an 'async' function cannot be declared in a file with '@set_file_target'
fn later() async -> i32 { return 1 }

// CHECK: file_line_contents.k:[[@LINE+1]]:1: error [SC431E]: a generator cannot be declared in a file with '@set_file_target'
fn gen() -> yield i32 { yield 1 }

class Base {
    fn Base(self) { }

    // CHECK: file_line_contents.k:[[@LINE+1]]:5: error [SC431E]: a virtual method or an override cannot be declared in a file with '@set_file_target'
    virtual fn tick(self) -> i32 { return 1 }
}

interface Shape {
    fn area(const self) -> i32
}

class Square impl Shape {
    fn Square(self) { }

    // CHECK: file_line_contents.k:[[@LINE+1]]:5: error [SC431E]: a method that implements an interface requirement cannot be declared in a file with '@set_file_target'
    fn area(const self) -> i32 { return 1 }
}

// CHECK: file_line_contents.k:[[@LINE+2]]:1: error [SC431E]: a '@handler(crash)' function cannot be declared in a file with '@set_file_target'
@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! { while true { } }

// CHECK: file_line_contents.k:[[@LINE+1]]:1: error [SC431E]: 'main' cannot be declared in a file with '@set_file_target'
fn main() -> i32 { return 0 }
