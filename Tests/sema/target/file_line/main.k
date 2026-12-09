// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// A file whose first item is `@set_file_target("avx2,fma")`: its
// level has the features, `defined!` follows that level, and importers see
// it. A call from this baseline file into it needs an unsafe context,
// its constructors and operators are implicit calls;
// a function taking a 256-bit vector by value is accepted in that file and
// refused from here, naming both levels. A plain record with no
// code of its own is usable from here. A file with the same line calls it
// freely.

import self::lib
import self::same

fn main() -> i32 {
    // CHECK: main.k:[[@LINE+2]]:13: error [SC001E]: call to 'kern' needs target features 'avx2' and 'fma', which 'main' is not built with
    // CHECK: lib.k:{{[0-9]+}}:5: note [I900N]: 'kern' has the features of its file's '@set_file_target("avx2,fma")' here
    var a = lib::kern(0.1, 10.0, -1.0)
    var b = unsafe lib::kern(0.1, 10.0, -1.0)
    var v: __builtin_f32x8
    // CHECK: main.k:[[@LINE+1]]:20: error [SC001E]: 'wide' takes '__builtin_f32x8' by value, which needs 'avx' at the calling file's CPU level: 'lib.k' is built with 'avx' and 'main.k' without
    var w = unsafe lib::wide(v)
    var h = unsafe lib::helper(1)
    // CHECK: main.k:[[@LINE+1]]:13: error [SC001E]: the constructor of 'Acc' needs target features 'avx2' and 'fma', which 'main' is not built with, and an implicit call cannot be marked 'unsafe'
    var c = lib::Acc(1)
    var p = lib::Plain { x: 1 }
    var s = unsafe same::from_same()
    return lib::AVX2_HERE + h + p.x
}
