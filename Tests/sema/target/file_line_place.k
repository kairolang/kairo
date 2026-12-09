// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// The file-scope target line is the file's first item: after an
// import or a declaration it is a placement error, which the parser reports.

import std

// CHECK: file_line_place.k:[[@LINE+2]]:1: error [SC001E]: '@set_file_target' is the first item of a file
// CHECK: file_line_place.k:[[@LINE+1]]:1: note [I900N]: only comments and blank lines may stand before it
@set_file_target("avx2")

fn f() { }

// CHECK: file_line_place.k:[[@LINE+1]]:1: error [SC001E]: '@set_file_target' is the first item of a file
@set_file_target("fma")

fn main() -> i32 { return 0 }
