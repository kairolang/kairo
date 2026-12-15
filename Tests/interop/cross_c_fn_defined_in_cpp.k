// A bodiless ffi "c" fn is defined by an extern "C" function in a C++ file
// linked with the program.
import std::io::println

ffi "c" fn c_twice(x: i32) -> i32

fn main() {
    println(f"{c_twice(21)}")
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/inputs/cross_c_twice.cpp -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 42
