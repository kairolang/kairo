// What two objects with one ABI number agree on, in part: the layout of the
// builtin types, of a closure, of a panic result and of a derived class, panic
// type ids, and symbol names.
// When a line below changes, raise KAIRO_ABI_NUMBER (Linker/API/LinkABI.k) in
// the same commit and change the number here with it: an object built before
// must not link with one built after.

import std::io

struct A { var x: i32 }
struct B { var y: i64 }

class <T> Base {
    pub var x: i64
    pub var y: T
}

// `z` sits in the tail padding of its base.
class Derived derives pub Base<i8> {
    pub var z: i8
}

// Windows returns it in a register because it is an aggregate.
pub fn plain() -> A {
    return A { x: 1 }
}

pub fn takes(f: *const (fn(i32) -> i32)) -> i32 {
    return 1
}

fn main() -> i32 {
    var a = 3
    var b = 4 as i64
    var f = fn (n: i32) -> i32 { return n + a + (b as i32) }
    io::println(f"bool? {sizeof (bool?)}")
    io::println(f"i64? {sizeof (i64?)}")
    io::println(f"string {sizeof string}")
    io::println(f"[i32] {sizeof [i32]}")
    io::println(f"\{i32: i32\} {sizeof {i32: i32}}")
    io::println(f"closure {sizeof f}, called {f(1)}")
    io::println(f"fn {sizeof fn(i32) -> i32}")
    io::println(f"panic result {sizeof Panic<i32, A, B>}")
    io::println(f"derived {sizeof Derived}, over it {sizeof Base<Derived>}")
    io::println(
        f"ids {__builtin_type_id<i32>()} {__builtin_type_id<string>()} {__builtin_type_id<[i32]>()}",
    )

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-musl, run-x86_64-linux-musl, llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -c --target=x86_64-linux-musl --test-panic-type -o %t.d/a.o --cache-dir %t.d/c
// RUN: %kairo %s --target=x86_64-linux-musl --test-panic-type -o %t.d/a.exe --cache-dir %t.d/c
// RUN: { %t.d/a.exe && python3 %S/inputs/abi_records.py %t.d/a.o && %nm %t.d/a.o; } | %FileCheck %s
// RUN: %if sysroot-x86_64-windows-msvc %{ %kairo %s -c --target=x86_64-windows-msvc --test-panic-type --emit llvm-ir -o %t.d/a.ll --cache-dir %t.d/c && %FileCheck %s --check-prefix=MSVC --input-file=%t.d/a.ll %}
// CHECK: bool? 2
// CHECK-NEXT: i64? 16
// CHECK-NEXT: string 16
// CHECK-NEXT: [i32] 16
// CHECK-NEXT: {i32: i32} 16
// CHECK-NEXT: closure 24, called 8
// CHECK-NEXT: fn 24
// CHECK-NEXT: panic result 16
// CHECK-NEXT: derived 16, over it 24
// CHECK-NEXT: ids 3071802656 2965486832 1524315297
// CHECK-NEXT: a.o: allocator records 1, number records 1 [1],
// CHECK: T _ZN16abi_number_guard5takesEP10__kairo_fnIFiiEE
// MSVC: define dso_local i32 @"?plain@abi_number_guard@@
