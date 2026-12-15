// A Kairo class declares a non-virtual method without a body; a C++ file that
// includes the module defines it out of line, and the Kairo caller reaches it.
import self::acc
import std::io::println

fn main() {
    var x = acc::Acc(40)
    println(f"{x.add(2)}")
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/acc.k %S/impl.cpp -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 42
