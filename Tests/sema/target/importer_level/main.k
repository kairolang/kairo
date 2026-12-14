// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error --allow-empty
//
// An importer computes `FS(d)` of a function declared in another file
// from the compile line, that file's line and `d`'s own `@target`:
// never from its own line. This file's line gives its functions `avx`; an
// `inline` or generic function of a baseline file is built without it here
// too, but one with no `@target` of its own adapts to its caller: a 256-bit
// vector passes it by value with nothing crossing between the two levels.
// A pointer, and a 128-bit vector, which has one form at every level, cross
// freely.

@set_file_target("avx2")

import self::base

pub fn use_it(p: *__builtin_f32x8, q: *__builtin_f32x4) {
    // CHECK-NOT: SC436E
    *p = base::twice(*p)
    *p = base::gen<__builtin_f32x8>(*p)
    base::through(p)
    *q = base::narrow(*q)
    var n = base::gen<i32>(1)
}
