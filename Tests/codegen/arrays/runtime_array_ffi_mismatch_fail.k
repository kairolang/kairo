// An `ffi "c"` function takes a runtime array as the pointer alone, so a call
// whose argument is shorter than the extent stops the program before the
// function is entered.

ffi "c" fn cmark(n: usize, const a: [i32; n], k: i32) -> i32

@no_inline
fn len(n: usize) -> usize {
    return n
}

fn main() -> i32 {
    var m           = len(3)
    var a: [i32; m] = [1; m]
    return cmark(len(5), a, 7)
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/runtime_array_ffi_mismatch.c -o %t.exe --cache-dir %t.d
// RUN: not --crash %t.exe 2>&1 | %FileCheck %s --implicit-check-not=called
// CHECK: argument has length 3, but parameter 'a' needs length 5
