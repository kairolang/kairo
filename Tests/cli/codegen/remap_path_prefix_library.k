// --remap-path-prefix covers the compiler's own library too: one program
// built against two copies of Lib/builtin in two directories gives the same
// objects and the same executable when each copy is mapped to one name. The
// library's paths are in the assert messages of alloc_raw.k, in the panic
// sites of string.k and hash_map.k, and with -g in the debug info.

import std::io

fn may(x: i32) panic(string) -> i32 {
    if x > 2 {
        panic "big"
    }

    return x
}

fn main() -> i32 {
    var v: [i32]
    var m: {string: i32}
    for var i: i32 = 0; i < 4; ++i {
        v.push(i)
        m[f"k{i}"] = i
    }

    try {
        io::println(f"{may(v.size() as i32)} {m.size()}")
    } catch e: string {
        io::println(e)
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d/g1 %t.d/g2 %t.d/o1 %t.d/o2
// RUN: %overlay_builtins %t.d/one
// RUN: %overlay_builtins %t.d/another/two
// RUN: cd %t.d/g1 && env KAIRO_NO_CACHE=1 %kairo_overlay %s -O0 -g -o m --cache-dir obj --builtins-dir=%t.d/one/builtin --remap-path-prefix=%t.d/one=/LIB --remap-path-prefix=%t.d/g1=/OUT
// RUN: cd %t.d/g2 && env KAIRO_NO_CACHE=1 %kairo_overlay %s -O0 -g -o m --cache-dir obj --builtins-dir=%t.d/another/two/builtin --remap-path-prefix=%t.d/another/two=/LIB --remap-path-prefix=%t.d/g2=/OUT
// RUN: diff -r %t.d/g1 %t.d/g2
// RUN: cd %t.d/o1 && env KAIRO_NO_CACHE=1 %kairo_overlay %s -O2 -o m --cache-dir obj --builtins-dir=%t.d/one/builtin --remap-path-prefix=%t.d/one=/LIB
// RUN: cd %t.d/o2 && env KAIRO_NO_CACHE=1 %kairo_overlay %s -O2 -o m --cache-dir obj --builtins-dir=%t.d/another/two/builtin --remap-path-prefix=%t.d/another/two=/LIB
// RUN: diff -r %t.d/o1 %t.d/o2
// RUN: %FileCheck %s --input-file=%t.d/g1/m --dump-input=never --implicit-check-not=%t.d
// CHECK: /LIB/builtin/
