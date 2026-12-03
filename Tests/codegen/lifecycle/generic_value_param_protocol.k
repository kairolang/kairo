// A generic method the coroutine protocol calls keeps a deducible by-value
// parameter: clang writes `await_suspend(handle)` itself and names no
// template argument, so `h: H` stays `H`. A loop over a `[M]` of a move-only
// class runs the builtin generators, whose awaiter has that shape, and
// still destroys each element once. A generic method with another name is
// handed over as usual.
import std::io::println

class M {
    pub var v: i32
    pub fn M(self, v: i32) { self.v = v }
    @move
    pub fn M(self, other: Self) = default
    fn op finally(self) { println(f"dtor {self.v}") }
}

class Aw {
    pub var n: i32 = 0
    pub fn Aw(self) {}
    pub inline fn await_ready(self) -> bool { return false }
    pub inline fn <H> await_suspend(self, h: H) { }
    pub inline fn await_resume(self) { }
    pub fn <T> take(self, x: T) { var y = x }
}

fn main() -> i32 {
    var a = Aw()
    a.await_suspend(1)
    a.take(M(9))
    println("-- vector")
    {
        var v: [M] = []
        v.push(M(1))
        v.push(M(2))
        var s: i32 = 0
        for x in v {
            s += x.v
        }
        println(f"sum {s}")
    }
    println("-- end")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=IR
// IR: template<class H> inline void Aw::await_suspend(H h) noexcept {
// IR: inline void Aw::take({{ ?}}::__kairo_param<T> x) noexcept {

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      dtor 9
// CHECK-NEXT: -- vector
// CHECK-NEXT: sum 3
// CHECK-NEXT: dtor 2
// CHECK-NEXT: dtor 1
// CHECK-NEXT: -- end
