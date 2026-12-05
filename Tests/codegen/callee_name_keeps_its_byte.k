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
// A definition whose name byte its forward declaration already holds walks
// to a later free byte. That walker must stay stealable: the call names
// below each keep their own 9 bytes, so clang's "requested here" for each
// instantiation of keep_copy is the call that asked for it. The source is
// compiled from a copy in its own directory, so the module name, and with it
// the byte layout of the emitted stream, does not depend on lit's cwd.
// RUN: rm -rf %t && mkdir -p %t/inputs
// RUN: cp %s %t/borrowed_copy_template.k
// RUN: cp %S/inputs/keep_copy_template.h %t/inputs/copies.h
// RUN: cd %t && { %kairo --print-cg --print-ir-no-deps borrowed_copy_template.k -o %t/x.exe --cache-dir %t/c 2>/dev/null || true; } | %FileCheck %s
//
// CHECK: identifier  borrowed   [{{[0-9]+}}:{{ *[0-9]+}}, 9)  "keep_copy"
// CHECK: identifier  borrowed   [{{[0-9]+}}:{{ *[0-9]+}}, 9)  "keep_copy"
// CHECK: identifier  borrowed   [{{[0-9]+}}:{{ *[0-9]+}}, 9)  "keep_copy"
