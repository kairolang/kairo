// A struct or class with a field `[T; len]` sized by an earlier integer
// field is runtime-shaped, and its shape class is fixed by its declaration:
// trailing (one runtime field, the last field), computed (one or two
// otherwise), tabled (three or more). A runtime-shaped field held by value
// adds its own runtime fields. Construction and field access are not
// lowered yet, so each declaration is SC116E, whose message names the
// class. Fixed arrays and `eval` lengths stay ordinary records. A class
// deriving from a runtime-shaped class counts the base's runtime fields.
eval K: usize = 4

struct Msg { var len: usize; var data: [u8; len] }
struct Packet { var n: u16; var words: [u32; n]; var m: u16; var tail: [u8; m]; var crc: u32 }
struct Deep { var l1: u8; var d1: [u8; l1]; var l2: u8; var d2: [u8; l2]; var l3: u8; var d3: [u8; l3]; var crc: u32 }
struct OneThenCrc { var n: u8; var d: [u8; n]; var crc: u32 }
struct WrapsTrailing { var k: u8; var inner: Msg }
struct WrapsBoth { var p: Packet; var q: Msg }
struct Expr { var n: u32; var d: [u8; n * K + 1] }
struct <T> Frame { var n: u32; var items: [T; n] }

class Buf {
    var n: u32
    var b: [u8; n]
}

struct Plain { var a: [u8; K]; var b: [u8; 3]; static s: i32 = 0 }

class Derived derives Buf { var x: i32 }

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: runtime_shape_classify.k:11:8: error [SC116E]: the runtime-shaped type 'Msg' (trailing, 1 runtime field) is not yet supported
// CHECK-DAG: runtime_shape_classify.k:12:8: error [SC116E]: the runtime-shaped type 'Packet' (computed, 2 runtime fields) is not yet supported
// CHECK-DAG: runtime_shape_classify.k:13:8: error [SC116E]: the runtime-shaped type 'Deep' (tabled, 3 runtime fields) is not yet supported
// CHECK-DAG: runtime_shape_classify.k:14:8: error [SC116E]: the runtime-shaped type 'OneThenCrc' (computed, 1 runtime field) is not yet supported
// CHECK-DAG: runtime_shape_classify.k:15:8: error [SC116E]: the runtime-shaped type 'WrapsTrailing' (trailing, 1 runtime field) is not yet supported
// CHECK-DAG: runtime_shape_classify.k:16:8: error [SC116E]: the runtime-shaped type 'WrapsBoth' (tabled, 3 runtime fields) is not yet supported
// CHECK-DAG: runtime_shape_classify.k:17:8: error [SC116E]: the runtime-shaped type 'Expr' (trailing, 1 runtime field) is not yet supported
// CHECK-DAG: runtime_shape_classify.k:18:12: error [SC116E]: the runtime-shaped type 'Frame' (trailing, 1 runtime field) is not yet supported
// CHECK-DAG: runtime_shape_classify.k:20:7: error [SC116E]: the runtime-shaped type 'Buf' (trailing, 1 runtime field) is not yet supported
// CHECK-DAG: runtime_shape_classify.k:27:7: error [SC116E]: the runtime-shaped type 'Derived' (computed, 1 runtime field) is not yet supported
