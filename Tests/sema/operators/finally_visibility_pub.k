// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/inputs/finally_visibility_pub -o %t.exe 2>&1 | %FileCheck %s --check-prefix=BUILD --allow-empty --implicit-check-not="error ["
// RUN: %t.exe | %FileCheck %s
// BUILD-NOT: S099E

import lib::*
import std::io::println

fn main() {
    var m = Marked()
    m.finally()
    var u = Unmarked()
    u.finally()
    println("both destroyed")
}

// CHECK: both destroyed
