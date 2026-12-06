// A Kairo object written as bitcode (`kcc -c -emit-llvm`) is Kairo code to
// the link that takes it alone: its ABI note says so, and the link brings
// in the Kairo library as it does for the native object. Without the note
// read from bitcode the link of q.bc.o had no library and failed on
// undefined builtin symbols.
//
// Where the records land in the bit stream follows the code before them:
// with this literal's length neither is byte-aligned, the case a plain
// byte scan misses.

fn main() -> i32 {
    var s = "abc"
    return (s.size() as i32) + 39
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: env KAIRO_NO_CACHE=0 %kcc -c -emit-llvm %s -o %t.d/q.bc.o
// RUN: od -An -tx1 -N4 %t.d/q.bc.o | %FileCheck %s --check-prefix=MAGIC
// MAGIC: {{42 43 c0 de|de c0 17 0b}}
// RUN: env KAIRO_NO_CACHE=0 %kcc -c %s -o %t.d/q.o
// RUN: env KAIRO_NO_CACHE=0 %kcc %t.d/q.bc.o -o %t.d/bc.exe && %t.d/bc.exe; test $? -eq 42
// RUN: env KAIRO_NO_CACHE=0 %kcc %t.d/q.o -o %t.d/native.exe && %t.d/native.exe; test $? -eq 42
