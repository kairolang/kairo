// `cout << endl` through names an import brings: endl is the member the
// manipulator overload of operator<< picks, its arguments deduced from that
// parameter, as for the qualified `cxx::std::endl`.

ffi "c++" import "iostream"
import cxx::std::{cout, endl}

fn main() -> i32 {
    cout << "C++" << endl
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s

// CHECK: C++
