// A function with `cpu` lines calls the cheapest variant at or below the build's level:
// the v1 variant for x86-64, the v3 one for x86-64-v3, with the same result. An input
// shorter than the `below` length takes the small path in both.

import std::io
import sys::pick

fn main() -> i32 {
    var xs: [u32; 100]
    for var i: usize = 0; i < 100; ++i {
        xs[i] = (i + 1) as u32
    }
    io::println(f"variant {pick::variant()} sum {pick::sum(xs[0..100])} small {pick::sum(xs[0..3])}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux, run-x86_64-linux-musl
// RUN: rm -rf %t.src %t.sys %t.v1.exe %t.v3.exe
// RUN: cp -r %S/../../Lib/sys %t.src
// RUN: cp %S/cpu_lib/pick.k %t.src/pick.k
// RUN: python3 %S/../../Scripts/sys_gen.py --sys %t.src gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys --target x86_64-linux-musl --mcpu=x86-64 %s -o %t.v1.exe
// RUN: %t.v1.exe | %FileCheck --check-prefix=LOW %s
// RUN: %kairo --sys-dir %t.sys --target x86_64-linux-musl --mcpu=x86-64-v3 %s -o %t.v3.exe
// RUN: %t.v3.exe | %FileCheck --check-prefix=HIGH %s
// LOW: variant 1 sum 5050 small 6
// HIGH: variant 3 sum 5050 small 6
