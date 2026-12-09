// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu haswell 2>&1 || true; } | %FileCheck %s --check-prefix=HSW --allow-empty
//
// A call into a function built with features its caller lacks:
// `need = FS(callee) - FS(caller)`. Not empty, the call stands in an unsafe
// context, which states the CPU was checked (with the fix-it);
// an implicit call has no place for `unsafe`. A function value
// drops the features, so taking one beyond the file's level needs an
// unsafe context too. A closure is its own function built
// at the file's level. In a haswell file `avx2` is in every
// function's level, so nothing is reported.

// HSW-NOT: error

@target("avx2")
fn k(a: i32) -> i32 { return a }

// The same features, and a superset: `need` is empty.
@target("avx2")
fn same(a: i32) -> i32 { return k(a) }

@target("avx2,fma")
fn superset(a: i32) -> i32 { return k(a) }

fn caller(a: i32) -> i32 {
    // CHECK: calls.k:[[@LINE+4]]:13: error [SC001E]: call to 'k' needs target feature 'avx2', which 'caller' is not built with
    // CHECK: fix-it:"{{.*}}calls.k":{[[@LINE+3]]:13-[[@LINE+3]]:13}:"unsafe "
    // CHECK: calls.k:16:1: note [I900N]: 'k' has '@target("avx2")' here
    // CHECK: calls.k:[[@LINE+1]]:13: note [I900N]: check the CPU first, or add '@target("avx2")' to 'caller'
    var x = k(a)
    var y = unsafe k(a)
    unsafe {
        x += k(a)
    }

    return x + y
}

fn caller_unsafe(a: i32) unsafe -> i32 { return k(a) }

fn values() -> i32 {
    // CHECK: calls.k:[[@LINE+3]]:13: error [SC001E]: taking 'k' as a value drops its target features ('avx2')
    // CHECK: fix-it:"{{.*}}calls.k":{[[@LINE+2]]:13-[[@LINE+2]]:13}:"unsafe "
    // CHECK: calls.k:16:1: note [I900N]: 'k' has '@target("avx2")' here
    var f = k
    var g = unsafe k
    return 0
}

@target("avx2")
fn outer() -> i32 {
    // CHECK: calls.k:[[@LINE+1]]:41: error [SC001E]: call to 'k' needs target feature 'avx2', which the closure is not built with
    var c = fn (x: i32) -> i32 { return k(x) }
    var d = fn (x: i32) -> i32 { return unsafe k(x) }
    return c(1) + d(1)
}

class Vec {
    var x: i32 = 0

    @target("avx2")
    fn Vec(self, v: i32) { self.x = v }

    @target("avx2")
    fn op + (self, o: Vec) -> Vec { return Vec(self.x + o.x) }
}

fn implicit() -> i32 {
    // CHECK: calls.k:[[@LINE+3]]:20: error [SC001E]: the constructor of 'Vec' needs target feature 'avx2', which 'implicit' is not built with, and an implicit call cannot be marked 'unsafe'
    // CHECK: calls.k:{{[0-9]+}}:5: note [I900N]: built with 'avx2' here
    // CHECK: calls.k:[[@LINE+1]]:20: note [I900N]: add '@target("avx2")' to 'implicit', or call a named function inside 'unsafe'
    var a = unsafe Vec(1)
    // CHECK: calls.k:[[@LINE+1]]:13: error [SC001E]: 'op +' of 'Vec' needs target feature 'avx2', which 'implicit' is not built with, and an implicit call cannot be marked 'unsafe'
    var c = a + a
    return c.x
}

@target("avx")
fn init_value() -> i32 { return 1 }

// CHECK: calls.k:[[@LINE+2]]:15: error [SC001E]: 'init_value' needs target feature 'avx', which a global's initializer is not built with, and an implicit call cannot be marked 'unsafe'
// CHECK: calls.k:[[@LINE+1]]:15: note [I900N]: call a named function inside 'unsafe' from a function instead
var gl: i32 = init_value()

fn main() -> i32 { return 0 }
