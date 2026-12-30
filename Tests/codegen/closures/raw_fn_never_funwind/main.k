// Under -funwind a function without `@unwind(never)` may be thrown through, so
// its name at an `@unwind(never)` pointer is an entry that ends the exception.
// The entry is one function in the program: each file that names the function, an
// arm and a container hold the same address. An `ffi "c"` function not marked
// `@unwind` gets one too; an `@unwind(never)` function is its own address.

import self::names

ffi "c" fn exported(x: i32) -> i32 {
    return x + 1
}

fn second(c: bool) -> names::Quiet {
    return if (c) => names::plain else => names::kept
}

fn main() -> i32 {
    var v: [names::Quiet] = []
    v.push(names::plain)
    v.push(exported)
    v.push(names::kept)
    var own:  unsafe fn(i32) -> i32 = names::kept
    var held: unsafe fn(i32) -> i32 = v[2]
    if names::first() != second(true) || names::first() != v[0] || held != own {
        return 1
    }

    return unsafe v[0](10) + unsafe v[1](10) + unsafe v[2](10) // 20 + 11 + 30
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -funwind -O0 -o %t.exe
// RUN: %t.exe; test $? -eq 61
// RUN: rm -f %t.exe
// RUN: %kairo %s -funwind -O2 -o %t.exe
// RUN: %t.exe; test $? -eq 61
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 61
