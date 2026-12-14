// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: { %kairo %s -c -o %t.d/x.o --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// RUN: %kairo %s -c -o %t.d/v3.o --target x86_64-linux-musl --mcpu x86-64-v3
// REQUIRES: default-sysroot
//
// A header imported into a `@set_file_target` file whose code runs when the
// program loads: no check of the CPU can come before it. A build whose own
// level has the line's features needs no check, and builds.

// CHECK: load_time.k:[[@LINE+1]]:1: error [SC472E]: 'load_time.h' runs 'setup' at load time, which this file's '@set_file_target' level would build
@set_file_target("avx2")

ffi "c" import "load_time.h"

pub fn f() -> i32 {
    return 1
}
