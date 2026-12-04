// A global initialized with a variant that has a payload is built at
// namespace scope, where nothing is captured; a match binding of an array
// payload binds the array in place and reads its elements.

import std::io

enum E { A { v: [i32; 3] }, B }
enum <T> Opt { Some { v: T }, None }

var g = E::A { v: [4, 5, 6] }
var o = Opt<i32>::Some { v: 30 }

fn third(const e: E) -> i32 {
    match e {
        case .A(const v) {
            return v[2]
        } case .B {
            return -1
        }
    }
}

fn get(o: Opt<i32>) -> i32 = match o {
    case .Some(var v) => v
    case .None        => -1
}

fn main() {
    io::println(f"g {third(g)} o {get(o)}")
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --match-full-lines < %t.out
// CHECK: g 6 o 30
