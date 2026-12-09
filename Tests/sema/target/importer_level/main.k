// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// An importer computes `FS(d)` of a function declared in another file
// from the compile line, that file's line and `d`'s own `@target`:
// never from its own line. This file's line gives its functions `avx`; an
// `inline` or generic function of a baseline file is built without it here
// too, so a 256-bit vector between the two is a by-value level mismatch. A pointer,
// and a 128-bit vector, which has one form at every level, cross freely.

@set_file_target("avx2")

import self::base

pub fn use_it(p: *__builtin_f32x8, q: *__builtin_f32x4) {
    // CHECK: main.k:[[@LINE+2]]:10: error [SC001E]: '__builtin_f32x8' is passed by value between 'use_it' (built with 'avx') and 'twice' (built without)
    // CHECK: base.k:{{[0-9]+}}:5: note [I900N]: 'twice' is built at its own file's level
    *p = base::twice(*p)
    // CHECK: main.k:[[@LINE+1]]:10: error [SC001E]: '__builtin_f32x8' is passed by value between 'use_it' (built with 'avx') and 'gen' (built without)
    *p = base::gen<__builtin_f32x8>(*p)
    base::through(p)
    *q = base::narrow(*q)
    var n = base::gen<i32>(1)
}
