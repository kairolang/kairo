ffi "c++" import "inputs/copies.h"

pub class Mv {
    pub var v: i32
    pub fn Mv(self) = default

    @move
    pub fn Mv(self, other: Self) {
        self.v  = other.v
        other.v = 0
    }
}

pub class Nt {
    pub var v: i32
    pub fn Nt(self) = default

    @copy
    pub fn Nt(self, const other: Self) = delete

    @move
    pub fn Nt(self, other: Self) = delete
}

fn keep_string(const s: string) -> i32 {
    return keep_copy(s)
}

fn keep_mv(const m: Mv) -> i32 {
    return keep_copy(m)
}

fn keep_nt(const n: Nt) -> i32 {
    return keep_copy(n)
}

fn main() -> i32 {
    var s = "hello"
    var m = Mv()
    var n = Nt()
    return keep_string(s) + keep_mv(m) + keep_nt(n) - 3
}

// --- lit wiring ---
// A borrowed value of a Kairo record that cannot be copied, handed to a C++
// template's `const T&` that its body copies: SC182E at the argument, with
// the `.copy()` fix-it only for a record that has a `copy` method, and a note
// at the template. Type checking reads the C++ body and reports the same.
// RUN: rm -rf %t.d
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="fix-it:"
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="in instantiation of" --implicit-check-not="fix-it:"
//
// CHECK-DAG: borrowed_copy_template.k:26:22: error [SC182E]: cannot copy a value of type 'string': it declares a move constructor and no copy constructor
// CHECK-DAG: fix-it:"{{.*}}borrowed_copy_template.k":{26:23-26:23}:".copy()"
// CHECK-DAG: borrowed_copy_template.k:30:22: error [SC182E]: cannot copy a value of type 'Mv': it declares a move constructor and no copy constructor
// CHECK-DAG: borrowed_copy_template.k:34:22: error [SC182E]: cannot copy a value of type 'Nt': its copy constructor is deleted
// CHECK-DAG: copies.h:4:24: note [I900N]: the C++ function is declared here: it takes the argument by reference, and its body copies it
