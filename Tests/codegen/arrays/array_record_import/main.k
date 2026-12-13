// Only the importer names a fixed array as a template argument or a
// pointee: its unit holds the array record, the imported module's does not,
// and the program links and runs.

import boxlib
import std::io

fn main() -> i32 {
    var b: boxlib::Box<[i32; 2]>
    b.x[0] = 5
    b.x[1] = 6
    var a: [i32; 2]  = [7, 8]
    var q: *[i32; 2] = &a
    (*q)[1] = 9
    var *got = boxlib::first(&b)
    io::println(f"{(*got)[0]} {(*got)[1]} {a[1]}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 5 6 9

// RUN: %kairo %s --print-cxx --cache-dir %t.d/cxx > %t.cxx
// RUN: %FileCheck %s --check-prefix=PRE < %t.cxx
// PRE: CXX PREAMBLE {{.*}}boxlib.k
// PRE-NOT: {{__kairo_arr[^a]}}
// PRE: CXX PREAMBLE {{.*}}main.k
// PRE: struct __kairo_arr {
