// A file that uses std::fs, sys::process, sys::sync and sys::time is compiled
// with -c and linked by a second command, which takes these modules from the
// Kairo library: std's root reaches none of them on a hosted target. On a target
// that loses std::fs or sys::process the library is built without it

import std::fs
import std::println
import sys::process
import sys::sync
import sys::time

fn main() {
    println(f"{(fs::read_to_string("in") ?? "").size()} bytes")

    var start = time::monotonic_ns()
    time::sleep_ns(1_000_000)
    println(f"slept {time::monotonic_ns() - start >= 1_000_000}")

    var word: u32 = 1
    sync::wake_all(const &word)
    process::exit(3)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// UNSUPPORTED: host-windows
// RUN: rm -rf %t.d && mkdir -p %t.d && printf 'four' > %t.d/in
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/c %kairo %s -c -o %t.d/k.o
// The first link builds the library, the second one reads it
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/c %kairo %t.d/k.o --kairo-lib -o %t.d/first.exe
// RUN: cd %t.d && not ./first.exe > first.txt && %FileCheck %s --input-file=first.txt
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/c %kairo %t.d/k.o --kairo-lib -o %t.d/second.exe
// RUN: cd %t.d && not ./second.exe > second.txt && %FileCheck %s --input-file=second.txt
// RUN: %if kcc %{ env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/kc %kcc -c %s -o %t.d/kcc.o %}
// RUN: %if kcc %{ env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/kc %kcc %t.d/kcc.o -o %t.d/kcc.exe %}
// RUN: %if kcc %{ cd %t.d && not ./kcc.exe > kcc.txt && %FileCheck %s --input-file=kcc.txt %}
// CHECK: 4 bytes
// CHECK-NEXT: slept true

// A bare machine loses both modules
// RUN: printf 'fn main() -> i32 {\n    return 0\n}\n' > %t.d/b.k
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/c %kairo --target=aarch64-unknown-none %t.d/b.k -c -o %t.d/b.o
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/c %kairo --target=aarch64-unknown-none %t.d/b.o --kairo-lib -o %t.d/b.elf
