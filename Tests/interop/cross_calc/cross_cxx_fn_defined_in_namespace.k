// A pub bodiless ffi "c++" fn of module calc is the C++ function of namespace
// calc, defined by a C++ file linked with the program.
import self::calc
import std::io::println

fn main() {
    println(f"{calc::cxx_twice(21)}")
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/calc.k %S/impl.cpp -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 42
