// A generic function's instance with every generic argument written is a
// value: as an untyped variable's initializer (local or global, bare or in
// parentheses) it is the instance's function pointer, and a call through the
// variable runs that instance. The bare name without arguments is SC094E
// (sema/expr_typer/generic_fn_initializer.k).

fn <T> two(x: T, y: T) -> T { return y }

var gg = two<i32>

fn main() -> i32 {
    var g = two<i32>
    var p = (two<i32>)
    var h: fn(i32, i32) -> i32 = two<i32>
    return g(1, 2) + h(3, 4) + gg(5, 6) + p(7, 8)
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error [
// DIAG-NOT: I011W
// RUN: %t.exe; test $? -eq 20
