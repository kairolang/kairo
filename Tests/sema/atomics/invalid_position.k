// `atomic T` is the type of a variable, a field, an element of an array of a
// constant length or the target of a pointer, or an alias outside a record. Else
// it is an error, never a plain T.

type Counter = atomic i64

struct <T> Box { var p: *T? }

class Stats { var hits: atomic i64 = 0; var each: [atomic i32; 4] = [0, 0, 0, 0] }

static total: atomic i64 = 0

fn accepted(n: *atomic i64, row: *[atomic i64; 2]) -> *atomic i64 {
    var a: atomic i64 = 1
    var b: Counter = 2
    var c = sizeof(atomic i64) + alignof(atomic i64)
    var d: Box<*atomic i64>? = null
    return n
}

fn by_value(n: atomic i64) { }

fn by_alias(n: Counter) { }

fn by_inout(@inout n: atomic i64) { }

fn returned() -> atomic i64 {
    return 0
}

fn casts(n: i64) {
    var a = n as atomic i64
}

fn arguments(a: *Box<atomic i64>, b: *[atomic i64], c: *{string: atomic i64}, d: *((atomic i64)?)) { }

fn arrays(a: *[[atomic i64; 2]]) { }

fn tuples(a: *(i32, atomic i64)) { }

fn sized(n: usize) {
    var row: [atomic i64; n] = [0; n]
}

enum Event { None, Count { n: atomic i64 } }

@layout(c) struct Wire { var n: atomic i32 }

union Bits { var n: atomic i32; var f: f32 }

class Named { pub type N = atomic i64 }

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: invalid_position.k:21:{{[0-9]+}}: error [SC510E]
// CHECK: 'atomic' cannot be written here: it is the type of a variable, a field, an array element
// CHECK: invalid_position.k:23:{{[0-9]+}}: error [SC510E]
// CHECK: invalid_position.k:25:{{[0-9]+}}: error [SC510E]
// CHECK: invalid_position.k:27:{{[0-9]+}}: error [SC510E]
// CHECK: invalid_position.k:32:{{[0-9]+}}: error [SC510E]
// CHECK: invalid_position.k:35:{{[0-9]+}}: error [SC510E]
// CHECK: generic code reads and writes its type parameter as a plain value
// CHECK: invalid_position.k:35:{{[0-9]+}}: error [SC510E]
// CHECK: invalid_position.k:35:{{[0-9]+}}: error [SC510E]
// CHECK: invalid_position.k:35:{{[0-9]+}}: error [SC510E]
// CHECK: invalid_position.k:37:{{[0-9]+}}: error [SC510E]
// CHECK: an array of atomics cannot be written here
// CHECK: generic code reads and writes its type parameter as a plain value
// CHECK: invalid_position.k:39:{{[0-9]+}}: error [SC510E]
// CHECK: invalid_position.k:42:{{[0-9]+}}: error [SC510E]
// CHECK: an array of atomics has a constant length
// CHECK: invalid_position.k:45:{{[0-9]+}}: error [SC510E]
// CHECK: a payload is copied out of its enum as a plain value
// CHECK: invalid_position.k:47:{{[0-9]+}}: error [SC510E]
// CHECK: a field of a '@layout(c)' or 'ffi "c"' struct is plain C data
// CHECK: invalid_position.k:49:{{[0-9]+}}: error [SC510E]
// CHECK: a union stores its other fields in the same bytes
// CHECK: invalid_position.k:51:{{[0-9]+}}: error [SC510E]
// CHECK: generic code can reach the alias as 'T::N', where it looks like any associated type
// CHECK-SAME: and is copied as a plain value
