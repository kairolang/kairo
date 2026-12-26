// The T of an `atomic T` is a scalar of 1, 2, 4 or 8 bytes. Every other T is an
// error that says why, wherever the type is written.

struct Pair { var a: i32; var b: i32 }

struct Empty { }

enum Shape { Dot, Circle { r: i64 } }

enum Color { Red, Green }

type Counter = atomic i64

type Call = fn () -> i32

fn accepted(a: *atomic i8, b: *atomic u16, c: *atomic i32, d: *atomic usize, e: *atomic bool,
            f: *atomic char, g: *atomic f32, h: *atomic f64, i: *atomic *i64, j: *atomic *i64?,
            k: *atomic Color, l: *const atomic i64, m: *Counter, n: *atomic byte) { }

fn text(p: *atomic string) { }

fn list(p: *atomic [i32]) { }

fn record(p: *atomic Pair) { }

fn pair(p: *atomic (i32, i32)) { }

fn array(p: *atomic [i32; 2]) { }

fn payloads(p: *atomic Shape) { }

fn wide(p: *atomic i128) { }

fn nothing(p: *atomic void) { }

fn empty(p: *atomic Empty) { }

fn maybe(p: *atomic i64?) { }

fn twice(p: *atomic atomic i64) { }

fn again(p: *atomic Counter) { }

fn both(p: *volatile atomic i64) { }

fn call(p: *atomic Call) { }

fn <T> any(p: *atomic T) { }

type Direct = atomic fn () -> i32

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: invalid_type.k:20:{{[0-9]+}}: error [SC508E]
// CHECK: 'string' is not trivially copyable
// CHECK: invalid_type.k:22:{{[0-9]+}}: error [SC508E]
// CHECK: is not trivially copyable
// CHECK: invalid_type.k:24:{{[0-9]+}}: error [SC508E]
// CHECK: 'Pair' is a record
// CHECK: invalid_type.k:26:{{[0-9]+}}: error [SC508E]
// CHECK: is a tuple
// CHECK: invalid_type.k:28:{{[0-9]+}}: error [SC508E]
// CHECK: '[i32; 2]' is an array
// CHECK: invalid_type.k:30:{{[0-9]+}}: error [SC508E]
// CHECK: 'Shape' is an enum with payloads
// CHECK: invalid_type.k:32:{{[0-9]+}}: error [SC508E]
// CHECK: 'i128' is 16 bytes
// CHECK: invalid_type.k:34:{{[0-9]+}}: error [SC508E]
// CHECK: 'void' holds no bytes
// CHECK: invalid_type.k:36:{{[0-9]+}}: error [SC508E]
// CHECK: 'Empty' is a record
// CHECK: invalid_type.k:38:{{[0-9]+}}: error [SC508E]
// CHECK: 'i64?' holds a value beside its null
// CHECK: invalid_type.k:40:{{[0-9]+}}: error [SC508E]
// CHECK: 'i64' is atomic already
// CHECK: invalid_type.k:42:{{[0-9]+}}: error [SC508E]
// CHECK: 'i64' is atomic already
// CHECK: invalid_type.k:44:{{[0-9]+}}: error [SC508E]
// CHECK: 'volatile' and 'atomic' are two rules for one place
// CHECK: invalid_type.k:46:{{[0-9]+}}: error [SC508E]
// CHECK: is a function type
// CHECK: invalid_type.k:48:{{[0-9]+}}: error [SC508E]
// CHECK: 'T' depends on a type parameter
// CHECK: invalid_type.k:50:{{[0-9]+}}: error [SC508E]
// CHECK: is a function type
