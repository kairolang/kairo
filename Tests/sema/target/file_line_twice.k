// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// One line per file; the first one, after comments, is
// accepted.

@set_file_target("avx2")
// CHECK: file_line_twice.k:[[@LINE+2]]:1: error [SC001E]: a file has one '@set_file_target'
// CHECK: file_line_twice.k:[[@LINE-2]]:1: note [I900N]: the file's '@set_file_target' is here
@set_file_target("fma")

fn helper() -> i32 { return 1 }
