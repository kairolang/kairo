// The promise of a generator answers a failed frame allocation, which C++
// takes to need a non-throwing `operator new` for the frame: the promises' own
// allocation functions are declared `noexcept` in the C++ view, so a C++
// host that compiles a coroutine of the library with exceptions on accepts them.
fn count() panic(Done) -> yield i32 {
    yield 1
}

struct Done { var n: i32 }

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.h
// RUN: %kairo %s --emit-headers %t.h
// RUN: %FileCheck %s --input-file=%t.h/builtin/coro/generator.hh
// CHECK: class YieldPromise {
// CHECK-NEXT: public : {{.*}}operator new(decltype(sizeof(0)) n) noexcept {
// CHECK: class PanicYieldPromise {
// CHECK-NEXT: public : {{.*}}operator new(decltype(sizeof(0)) n) noexcept {
