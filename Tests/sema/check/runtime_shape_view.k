// `buf as view S` reads bytes as a runtime-shaped S: a `(*S)?`, checked
// when formed (SC116E until that check is lowered). A type that is not
// runtime-shaped is SC457E; the operand is any sequence of bytes.
// `view` is contextual: a type or a variable may still be named `view`.
struct Packet { var n: u16; var words: [u32; n]; var crc: u32 }
struct Plain { var a: i32 }

fn main() -> i32 {
    var buf: [u8] = [1u8, 2u8, 0u8, 0u8]
    var *v? = buf as view Packet
    var bad: i32 = buf as view Packet
    var w = buf as view Plain
    var x = buf as view i32
    var s = 3.5 as view Packet
    var view = 4
    return view
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: runtime_shape_view.k:5:8: error [SC116E]: the runtime-shaped type 'Packet' (computed, 1 runtime field) is not yet supported
// CHECK-DAG: runtime_shape_view.k:10:15: error [SC116E]: 'as view' is not yet supported
// CHECK-DAG: runtime_shape_view.k:11:20: error [{{SC[0-9]+}}E]: cannot convert '*Packet?' to 'i32'
// CHECK-DAG: runtime_shape_view.k:12:13: error [SC457E]: 'as view' reads bytes as a runtime-shaped struct or class; 'Plain' has no field sized by another
// CHECK-DAG: runtime_shape_view.k:13:13: error [SC457E]: 'as view' reads bytes as a runtime-shaped struct or class; 'i32' has no field sized by another
// CHECK-DAG: runtime_shape_view.k:14:13: error [{{SC[0-9]+}}E]: {{.*}}'f64'{{.*}}
