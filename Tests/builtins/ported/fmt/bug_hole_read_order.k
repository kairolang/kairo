// The holes of an f-string are evaluated left to right: a hole that reads a
// mutable global sees its value before a later hole's call runs.

import std::io::*

var CODE: i32 = 0
var COUNTER: i32 = 0

fn ck(const got: string, const want: string, id: i32, const name: string) {
    if !(got == want) {
        println(f"FAIL {name}: got [{got}] want [{want}]")
        if CODE == 0 {
            CODE = id
        }
    }
}

fn next() -> i32 {
    COUNTER += 1
    return COUNTER
}

fn main() -> i32 {
    COUNTER = 0
    ck(f"{COUNTER}{next()}{COUNTER}{next()}{COUNTER}", "01122", 1, "reads around calls")
    COUNTER = 0
    ck(f"{COUNTER:>3}|{next()}|{COUNTER:>3}", "  0|1|  1", 2, "reads with specs around a call")
    if CODE == 0 {
        println("ok")
    }

    return CODE
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK-NOT: FAIL
// CHECK: ok
