// A `<T: type>` body that passes its own parameter on to a generic
// function's by-value `x: T`: the callee's parameter is the caller's object
// at a destructive instance, which C++ cannot deduce, so the call names the
// callee's arguments. A `: type` function's own parameter stays by value
// (a call of it may still deduce), so only the callee's side is checked
// here: the program builds and runs.
import std::io::println

class M {
    pub var v: i32
    pub fn M(self, v: i32) { self.v = v }
    @move
    pub fn M(self, other: Self) = default
    fn op finally(self) { println(f"dtor {self.v}") }
}

fn <T> g(x: T) { var y = x }

fn <T: type> d(x: T) { g(x) }

fn main() -> i32 {
    d(M(1))
    println("-- end")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo -fduck-generics %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=IR
// IR: template<class T> inline void d(T x) noexcept {
// IR-NEXT: g<T>(

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      dtor 1
// CHECK:      -- end
