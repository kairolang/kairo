// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// A file with a `@set_file_target` line declares no global or static whose
// initializer or destructor runs code: each runs with no
// call that could check the CPU. That covers a class's `static`, a static
// local, and a destructor the compiler writes for a record holding a
// string or an array. A constant initializer and a trivial destructor are
// fine.

@set_file_target("avx2")

fn rt() -> i32 { return 3 }

struct Holder {
    var v: [i32]
}

pub class K {
    // CHECK: file_line_statics.k:[[@LINE+1]]:9: error [SC001E]: a static with a run-time initializer cannot be declared in a file with '@set_file_target'
    pub static sv: i32 = rt()
    pub static ok: i32 = 4
}

// CHECK: file_line_statics.k:[[@LINE+1]]:5: error [SC001E]: a global with a destructor cannot be declared in a file with '@set_file_target'
pub var g_vec: [i32]
// CHECK: file_line_statics.k:[[@LINE+1]]:1: error [SC001E]: a global with a destructor cannot be declared in a file with '@set_file_target'
var g_hold: Holder
pub var g_const: i32 = 7

pub fn f() -> i32 {
    // CHECK: file_line_statics.k:[[@LINE+1]]:5: error [SC001E]: a static with a run-time initializer cannot be declared in a file with '@set_file_target'
    static loc: i32 = rt()
    // CHECK: file_line_statics.k:[[@LINE+1]]:5: error [SC001E]: a static with a destructor cannot be declared in a file with '@set_file_target'
    static s: string = "x"
    static k: i32 = 1
    return loc + k
}
