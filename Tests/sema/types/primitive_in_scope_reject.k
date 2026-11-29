// RUN: { %kairo %s -c -o %t.o 2>&1 || true; } | %FileCheck %s --implicit-check-not='I003E'
// A primitive keyword after `::` names no member of any scope: `i32` is not
// an identifier, so no table holds it. Each use is R025E with a fix-it that
// writes the primitive bare, never an unresolved type reaching codegen.

ffi "c++" import "vector"

struct N { var x: i32 = 0 }

struct <T> Box { var t: i32 = 0 }

class Holder {
    var f: cxx::std::i64<N>
}

fn take(p: cxx::std::bool<i32>) {}

fn main() -> i32 {
    var a: cxx::i32<N>
    var b: cxx::std::i32<unsafe *N>
    var c: cxx::std::f64
    var d: [cxx::u8]
    var e: Box<i32>::i32
    var f: cxx::std::f8
    return 0
}

// CHECK: primitive_in_scope_reject.k:13:22: error [R025E]: no type named 'i64' in 'std'
// CHECK: fix-it:{{.*}}:{13:12-13:28}:"i64"
// CHECK: 'i64' is a primitive type: it belongs to no scope and takes no generic arguments
// CHECK: primitive_in_scope_reject.k:16:22: error [R025E]: no type named 'bool' in 'std'
// CHECK: primitive_in_scope_reject.k:19:17: error [R025E]: no type named 'i32' in 'cxx'
// CHECK: fix-it:{{.*}}:{19:12-19:23}:"i32"
// CHECK: primitive_in_scope_reject.k:20:22: error [R025E]: no type named 'i32' in 'std'
// CHECK: primitive_in_scope_reject.k:21:22: error [R025E]: no type named 'f64' in 'std'
// CHECK: primitive_in_scope_reject.k:22:18: error [R025E]: no type named 'u8' in 'cxx'
// CHECK: primitive_in_scope_reject.k:23:22: error [R025E]: no type named 'i32' in 'Box'
// CHECK: primitive_in_scope_reject.k:24:22: error [R025E]: no type named 'f8' in 'std'
// CHECK: fix-it:{{.*}}:{24:12-24:24}:"f8e4m3"
