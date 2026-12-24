// A function declared in a function body may give a parameter a default, and one
// local function may call another with its default left out.

import std::io

fn base() -> i32 {
    return 10
}

fn main() -> i32 {
    fn add(n: i32, by: i32 = 4) -> i32 {
        return n + by
    }

    fn twice(n: i32, by: i32 = base() + 1) -> i32 {
        return add(n) + add(n, by: by)
    }

    io::println(f"{add(2)} {add(2, 5)} {twice(1)} {twice(1, 2)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: 6 7 17 8
