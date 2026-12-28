// A function or a closure whose own parameter is a plain `unsafe fn` goes by name
// where the parameter is an `@unwind(never)` one: whatever it is given there also
// converts to its own. The other way does not hold: a function that asks for an
// `@unwind(never)` pointer is not given to one that passes a plain pointer.

import std::io::println

type Quiet = @unwind(never) unsafe fn(i32) -> i32

fn twice(x: i32) -> i32 {
    return 2 * x
}

fn install(i: unsafe fn(Quiet)) {
    unsafe i(twice)
}

fn plain(f: unsafe fn(i32) -> i32) {
    println(f"plain {unsafe f(3)}")
}

eval if defined!(REJECT) {
    fn loose(i: unsafe fn(unsafe fn(i32) -> i32)) { }

    fn quiet(f: Quiet) { }

    fn refused() {
        loose(quiet)
    }
}

fn main() -> i32 {
    install(plain)
    install(
        fn (f: unsafe fn(i32) -> i32) {
            println(f"closure {unsafe f(4)}")
        },
    )

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -funwind -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: plain 6
// CHECK-NEXT: closure 8
// RUN: { %kairo %s -DREJECT --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=NO --implicit-check-not="error ["
// NO: raw_fn_never_param.k:28:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'loose'
