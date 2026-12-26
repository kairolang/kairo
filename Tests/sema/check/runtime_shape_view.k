// A runtime-shaped record is refused until its layout is lowered (SC116E).
// `view` is an ordinary name: a variable may be called `view`.
struct Packet { var n: u16; var words: [u32; n]; var crc: u32 }
struct Plain { var a: i32 }

fn main() -> i32 {
    var buf: [u8] = [1u8, 2u8, 0u8, 0u8]
    var view = 4
    return view
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: runtime_shape_view.k:3:8: error [SC116E]: the runtime-shaped type 'Packet' (computed, 1 runtime field) is not yet supported
