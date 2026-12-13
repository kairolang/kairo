// The cached Kairo library is built for one stack size: its files read
// __KAIRO_STACK_SIZE__ and its runtime gets it as a -D. A link with another
// --stack-size builds a library of its own, a link with the first size
// reuses the first, and each program prints the value it was built for.
// KAIRO_CACHE_DIR points at %t, so the test never touches a real cache.
import std::io

eval if !defined!(__KAIRO_STACK_SIZE__) {
    macro __KAIRO_STACK_SIZE__! { 1048576 }
}

pub eval STACK_SIZE: usize = __KAIRO_STACK_SIZE__!

fn main() -> i32 {
    std::io::print(f"stack {STACK_SIZE}\n")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.c %t.d && mkdir -p %t.c %t.d
// RUN: env KAIRO_CACHE_DIR=%t.c env KAIRO_NO_CACHE=0 %kairo %s -c --emit-scope=inputs -o %t.d/def.o
// RUN: env KAIRO_CACHE_DIR=%t.c env KAIRO_NO_CACHE=0 %kairo %t.d/def.o --kairo-lib -o %t.d/def.exe
// RUN: %t.d/def.exe | %FileCheck %s --check-prefix=DEF
// DEF: stack 8388608
// RUN: ls %t.c/lib | grep -c . | grep -x 1 > /dev/null
// RUN: env KAIRO_CACHE_DIR=%t.c env KAIRO_NO_CACHE=0 %kairo %s --stack-size=3M -c --emit-scope=inputs -o %t.d/set.o
// RUN: env KAIRO_CACHE_DIR=%t.c env KAIRO_NO_CACHE=0 %kairo %t.d/set.o --kairo-lib --stack-size=3M -o %t.d/set.exe
// RUN: %t.d/set.exe | %FileCheck %s --check-prefix=SET
// SET: stack 3145728
// RUN: ls %t.c/lib | grep -c . | grep -x 2 > /dev/null
// RUN: env KAIRO_CACHE_DIR=%t.c env KAIRO_NO_CACHE=0 %kairo %t.d/def.o --kairo-lib -o %t.d/again.exe
// RUN: %t.d/again.exe | %FileCheck %s --check-prefix=DEF
// RUN: ls %t.c/lib | grep -c . | grep -x 2 > /dev/null
// RUN: rm -rf %t.c %t.d
