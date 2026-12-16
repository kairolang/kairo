// Statics with one parameter list in `extend` blocks of two instances
// (`Box<i8>`, `Box<u8>`), and in a partial target's block beside the
// primary's generic block (`Box<*X>`, `Box<K>`), are separate functions:
// each block's statics live in a struct of their own, so none is declared
// twice to the backend.

import std::io::println

class <T> Box { var v: T }

extend Box<i8> {
    static fn tag() -> i32 {
        return 1
    }
}

extend Box<u8> {
    static fn tag() -> i32 {
        return 2
    }
}

extend <K> Box<K> {
    static fn kind() -> i32 {
        return 10
    }
}

extend <X> Box<*X> {
    static fn kind() -> i32 {
        return 30
    }

    static fn deref(p: *X) -> X {
        return *p
    }
}

fn main() -> i32 {
    var n: i32 = 7
    var a = Box<i8>::tag()
    var b = Box<u8>::tag()
    var c = Box<i32>::kind()
    var d = Box<*i32>::deref(&n)
    println(f"{a} {b} {c} {d}")
    // CHECK: 1 2 10 7
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// The partial target's struct is named by its arguments, its own
// parameter by position.
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX-DAG: struct __kairo_ext_Box__of_signed_schar {
// CXX-DAG: struct __kairo_ext_Box__of_unsigned_schar {
// CXX-DAG: struct __kairo_ext_Box__of__u_ukairo_uft0_p {
// CXX-DAG: struct __kairo_ext_Box {
