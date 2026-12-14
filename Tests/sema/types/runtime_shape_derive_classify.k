// A class may derive from a runtime-shaped class: the base's fields come
// first in the same object, so the shape class is counted over the base's
// fields and the class's own, as for a runtime-shaped field held by value.
// A base with no runtime field adds nothing. Each runtime-shaped
// declaration is one SC116E naming its class and count, with no separate
// error for the derive.
class Base {
    var n: u32
    var b: [u8; n]
}

class OnlyBase derives Base { }
class TailAfter derives Base { var x: i32 }
class TwoRuntime derives Base { var m: u16; var c: [u8; m] }
class ThreeRuntime derives TwoRuntime { var k: u8; var d: [u8; k] }

class Plain { var len: u32; var tag: i32 }
class OwnOnly derives Plain { var c: u8; var d: [u8; c] }
class PlainChild derives Plain { var z: i32 }

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: runtime_shape_derive_classify.k:7:7: error [SC116E]: the runtime-shaped type 'Base' (trailing, 1 runtime field) is not yet supported
// CHECK-DAG: runtime_shape_derive_classify.k:12:7: error [SC116E]: the runtime-shaped type 'OnlyBase' (trailing, 1 runtime field) is not yet supported
// CHECK-DAG: runtime_shape_derive_classify.k:13:7: error [SC116E]: the runtime-shaped type 'TailAfter' (computed, 1 runtime field) is not yet supported
// CHECK-DAG: runtime_shape_derive_classify.k:14:7: error [SC116E]: the runtime-shaped type 'TwoRuntime' (computed, 2 runtime fields) is not yet supported
// CHECK-DAG: runtime_shape_derive_classify.k:15:7: error [SC116E]: the runtime-shaped type 'ThreeRuntime' (tabled, 3 runtime fields) is not yet supported
// CHECK-DAG: runtime_shape_derive_classify.k:18:7: error [SC116E]: the runtime-shaped type 'OwnOnly' (trailing, 1 runtime field) is not yet supported
