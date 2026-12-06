// In a file with no ffi import, `defined!` of a name that is no Kairo macro
// and no -D name is decided by the preprocessor from the target's predefined
// macros, which is all the file can see: any other name is not defined. So
// a fallback under `!defined!(SIZE)` defines SIZE! without -D SIZE and gives
// way to -D SIZE=<n>, and a branch on a name nobody defines defines no
// macro. Its other text stays for Sema, which drops it.

import std::io::println

eval if !defined!(SIZE) {
    macro SIZE! { 64 }
}

eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    macro PICK! { dead_pick!() }
} else {
    macro PICK! { 7 }
}

eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) || false {
    fn f() -> i32 { return dead_f!() }
} else if !defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    fn f() -> i32 { return 3 }
} else {
    fn f() -> i32 { return dead_else!() }
}

fn main() -> i32 {
    println(f"{SIZE!} {PICK!} {f()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: { %kairo %s --type-check-only -D SIZE=128 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// RUN: %kairo %s --dump-preprocessed | %FileCheck %s --check-prefix=PP --implicit-check-not=dead_
// PP: eval if ! defined ! ( SIZE ) {
// PP: eval if defined ! ( __KAIRO_TEST_NO_SUCH_MACRO__ ) {
// PP: } else {
// PP: eval if defined ! ( __KAIRO_TEST_NO_SUCH_MACRO__ ) || false {
// PP-NEXT: fn f ( ) -> i32 { return <unknown_macro> }
// PP-NEXT: } else if ! defined ! ( __KAIRO_TEST_NO_SUCH_MACRO__ ) {
// PP-NEXT: fn f ( ) -> i32 { return 3 }
// PP-NEXT: } else {
// PP-NEXT: fn f ( ) -> i32 { return <unknown_macro> }

// REQUIRES: clang
// RUN: rm -rf %t.d %t.e %t.exe %t2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: 64 7 3
// RUN: %kairo %s -D SIZE=128 -o %t2.exe --cache-dir %t.e
// RUN: %t2.exe | %FileCheck %s --check-prefix=SIZED
// SIZED: 128 7 3
