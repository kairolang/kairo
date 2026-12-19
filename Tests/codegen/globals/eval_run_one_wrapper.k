// Consecutive eval bindings of one namespace share one namespace block in
// the backend form, their declarations and their definitions alike; a
// binding in another namespace opens a block of its own. A block per
// binding made the backend's time grow with the square of a module's
// constants.

eval R: i32 = 1

module m {
    pub eval A: i32 = 1
    pub eval B: i32 = 2
    eval P: i32     = 5
    pub eval C: i32 = P - 2
}

module n {
    pub eval D: i32 = 4
}

fn main() -> i32 { return R + m::A + m::B + m::C + n::D - 11 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -c --cache-dir %t.cxx.d --print-ir-no-deps 2>/dev/null || true; } | %FileCheck %s --check-prefix=IR
// IR-LABEL: CODEGEN C++: {{.*}}eval_run_one_wrapper.k
// IR: namespace {{[A-Za-z0-9_]+}} {
// IR-NEXT: extern signed int const R;
// IR-NEXT: }
// IR-NEXT: namespace {{[A-Za-z0-9_]+}}::m {
// IR-NEXT: extern signed int const A;
// IR-NEXT: extern signed int const B;
// IR-NEXT: extern signed int const P;
// IR-NEXT: extern signed int const C;
// IR-NEXT: }
// IR-NEXT: namespace {{[A-Za-z0-9_]+}}::n {
// IR-NEXT: extern signed int const D;
// IR-NEXT: }
// IR-NEXT: namespace {{[A-Za-z0-9_]+}} {
// IR-NEXT: signed int main() noexcept;
// IR-NEXT: }
// IR-NEXT: namespace {{[A-Za-z0-9_]+}} {
// IR-NEXT: inline constexpr signed int const R = 1;
// IR-NEXT: }
// IR-NEXT: namespace {{[A-Za-z0-9_]+}}::m {
// IR-NEXT: inline constexpr signed int const A = 1;
// IR-NEXT: inline constexpr signed int const B = 2;
// IR-NEXT: inline constexpr signed int const P = 5;
// IR-NEXT: inline constexpr signed int const C = {{.*}}::m::P{{.*}};
// IR-NEXT: }
// IR-NEXT: namespace {{[A-Za-z0-9_]+}}::n {
// IR-NEXT: inline constexpr signed int const D = 4;
// IR-NEXT: }
// IR-NEXT: namespace {{[A-Za-z0-9_]+}} {
// IR-NEXT: signed int main() noexcept {
// IR-NEXT: return {{.*}};
// IR-NEXT: }
// IR-NEXT: }
// IR-NEXT: int main() noexcept {

// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d/k
// RUN: %t.exe
