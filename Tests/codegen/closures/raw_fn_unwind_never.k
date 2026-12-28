// `@unwind(never) unsafe fn` is the raw pointer no exception leaves,
// `R(*)(A) noexcept`. It converts by itself to the `unsafe fn` that may
// unwind and to a `fn` value; the name of a function that cannot unwind, and
// a closure that captures nothing, convert to it by themselves; any other
// `unsafe fn` takes an unsafe cast. An unoptimized build calls through it
// with a landing pad that terminates; a call through the type that may unwind
// is a plain call of the pointer.

ffi "c++" import "raw_fn_unwind.hh"

@unwind(never) fn twice(x: i32) -> i32 {
    return x * 2
}

fn thrice(x: i32) -> i32 {
    return x * 3
}

fn pick(x: i32) -> i32 {
    return x
}

fn pick(x: i64) -> i64 {
    return x + 100
}

fn <T> same(x: T) -> T {
    return x
}

fn run(f: @unwind(never) unsafe fn(i32) -> i32, x: i32) -> i32 {
    unsafe { return f(x) }
}

fn run_any(f: unsafe fn(i32) -> i32, x: i32) -> i32 {
    unsafe { return f(x) }
}

fn <T> apply(f: @unwind(never) unsafe fn(T) -> T, x: T) -> T {
    unsafe { return f(x) }
}

struct Table {
    var act: @unwind(never) unsafe fn(i32) -> i32
}

static global: @unwind(never) unsafe fn(i32) -> i32 = twice

fn main() -> i32 {
    var n: @unwind(never) unsafe fn(i32) -> i32 = twice
    var d: unsafe fn(i32) -> i32 = n
    var v: fn(i32) -> i32 = n
    var t = Table { act: thrice }
    var c = unsafe (get_cb() as @unwind(never) unsafe fn(i32) -> i32)

    var sum = run(twice, 1)                                   // 2
    sum += run(n, 2)                                          // 4
    sum += run_any(n, 3)                                      // 6
    sum += unsafe d(4)                                        // 8
    sum += v(5)                                               // 10
    sum += run(thrice, 1)                                     // 3
    sum += run(pick, 1)                                       // 1
    sum += run(same<i32>, 1)                                  // 1
    sum += run(fn (x: i32) -> i32 { return x + 1 }, 1)        // 2
    sum += apply(twice, 2)                                    // 4
    sum += unsafe t.act(2)                                     // 6
    sum += unsafe global(1)                                   // 2
    sum += run(c, 3)                                          // 3
    return sum
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -O0 -o %t.d/a0 --cache-dir %t.d/c0
// RUN: %t.d/a0; test $? -eq 52
// RUN: %kairo %s -O2 -o %t.d/a2 --cache-dir %t.d/c2
// RUN: %t.d/a2; test $? -eq 52
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX: signed int twice(signed int x) noexcept {
// CXX: signed int run( ::__kairo_raw_fn<signed int(signed int) noexcept> f, signed int x) noexcept {
// CXX: __kairo_raw_call(f)
// CXX: signed int run_any( ::__kairo_raw_fn<signed int(signed int)> f, signed int x) noexcept {
// CXX-NOT: __kairo_raw_call
// CXX: inline T apply(
