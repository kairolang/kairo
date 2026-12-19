import lib

fn main() -> i32 {
    lib::quiet()
    return lib::main() + 2        // lib's main is called, not run as the program
}

// --- lit wiring -----------------------------------------------------------
// lib.k has a main of its own: it must not become a second global main, and
// `lib::main()` must resolve as any imported function does.
//
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 42
