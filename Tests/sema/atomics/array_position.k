// An array of atomics may stand where one atomic may and nowhere else: in each
// other place it is an error, never an array of plain values.

type Row = [atomic i64; 2]

struct Grid { var rows: [[atomic i64; 2]; 3] }

static all: Row = [0, 0]

fn accepted(a: *Row) -> usize {
    var b: Row = [1, 2]
    for i in 0..b.size() {
        b[i] = 3
    }

    return sizeof(Row) + alignof([atomic i64; 2])
}

enum Event { None, Count { n: [atomic i64; 2] } }

union Bits { var n: [atomic i32; 2]; var f: f32 }

@layout(c) struct Wire { var n: [atomic i32; 2] }

ffi "c" struct Outer { var n: [atomic i32; 2] }

class Named {
    pub type N = [atomic i64; 2]
}

fn by_value(const a: [atomic i64; 2]) { }

fn by_alias(const a: Row) { }

fn lists(a: *[Row], b: *{string: [atomic i64; 2]}) { }

fn <T> size(a: *T) -> usize {
    return sizeof(T)
}

fn deduced(a: *Row) -> usize {
    return size(a)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK-DAG: array_position.k:19:{{[0-9]+}}: error [SC510E]: an array of atomics cannot be written here: it is the type of a variable
// CHECK-DAG: a payload is copied out of its enum as a plain value
// CHECK-DAG: array_position.k:21:{{[0-9]+}}: error [SC510E]
// CHECK-DAG: a union stores its other fields in the same bytes
// CHECK-DAG: array_position.k:23:{{[0-9]+}}: error [SC510E]
// CHECK-DAG: array_position.k:25:{{[0-9]+}}: error [SC510E]
// CHECK-DAG: array_position.k:27:{{[0-9]+}}: error [SC510E]
// CHECK-DAG: array_position.k:31:{{[0-9]+}}: error [SC510E]
// CHECK-DAG: array_position.k:33:{{[0-9]+}}: error [SC510E]
// CHECK-DAG: array_position.k:35:16: error [SC510E]
// CHECK-DAG: array_position.k:35:34: error [SC510E]
// CHECK-DAG: generic code reads and writes its type parameter as a plain value
// CHECK-DAG: array_position.k:42:{{[0-9]+}}: error [SC063E]
