// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// A file with a `@set_file_target` line reads its headers at the line's
// level. An `inline` body that names a function only that level declares is
// built once, in the file's own object, and importers call it there. That
// cannot hold for a generic body, built in every object that uses an
// instance, nor for a body whose signature passes a vector by value in a
// form that differs between the line's level and the compile line's.

@set_file_target("avx2")

ffi "c" import "level_only.h"

pub inline fn plain() {
    only_avx2()
}

pub inline fn everywhere_only() {
    everywhere()
}

pub fn <T> each(x: T) {
    // CHECK: shared_body.k:[[@LINE+1]]:5: error [SC473E]: generic function 'each' names 'only_avx2', which 'level_only.h' declares only at this file's '@set_file_target' level
    only_avx2()
}

pub inline fn wide(x: __builtin_f32x8) -> __builtin_f32x8 {
    // CHECK: shared_body.k:[[@LINE+1]]:5: error [SC473E]: inline function 'wide' names 'only_avx2', which 'level_only.h' declares only at this file's '@set_file_target' level
    only_avx2()
    return x
}

// CHECK: level_only.h:{{[0-9]+}}:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: 'only_avx2' is declared here
