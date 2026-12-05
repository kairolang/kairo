// A `: type` parameter's value passed to an imported C or C++ function
// that is not a template: which overload takes it is each instance's
// question, as for an overload set of templates, so the call is left to
// the instance. `cxx::std::abs` is declared in two C++ scopes (`::abs`
// and the libc++ math overloads) and reached through `std::abs`.

ffi "c++" import "cstdlib";
ffi "c++" import "inputs/duck_cxx_overload.h";
import std::io::println

fn <T: type> magnitude(x: T) -> T {
    return cxx::std::abs(x)
}

fn <T: type> tag(x: T) -> i32 {
    return pick(x)
}

fn <T: type> scoped(x: T) -> i32 {
    return ovl::which(x)
}

fn main() -> i32 {
    println(f"{magnitude(-3)} {magnitude(-2.5)}")
    println(f"{tag(7)} {tag(0.5)}")
    println(f"{scoped(7 as i64)} {scoped(0.5 as f32)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -fduck-generics --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -fduck-generics -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: 3 2.5
// OUT-NEXT: 1 2
// OUT-NEXT: 10 20
