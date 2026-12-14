// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// A file with a `@set_file_target` line reads its headers at the line's
// level. A function only that level declares may be called, but its address
// is no function anywhere else in the program, so it is not taken.

@set_file_target("avx2")

ffi "c" import "level_only.h"

pub fn calls() {
    only_avx2()
    everywhere()
}

pub fn values() {
    var e = everywhere
    // CHECK: address.k:[[@LINE+1]]:13: error [SC471E]: cannot take the address of 'only_avx2': 'level_only.h' declares it only at this file's '@set_file_target' level
    var o = only_avx2
    e()
    o()
}
