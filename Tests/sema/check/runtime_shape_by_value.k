// A runtime-shaped struct has a size each object fixes when it is built, so
// it is never held by value where a size must be fixed or the value would
// be copied or moved (SC412E): an element of a fixed array, a value of a map,
// a tuple member, the payload of a nullable or an enum, a generic argument,
// a by-value parameter, a return value. A pointer, a `const` or `@inout`
// parameter, a vector `[Msg]` and a field of another record are fine (the
// record is then runtime-shaped too, SC116E until it is lowered).
struct Msg { var len: usize; var data: [u8; len] }
struct Holds { var k: u8; var m: Msg }
struct <T> Box { var v: *T }

enum Ev { Got { m: Msg }, None }

fn by_value(m: Msg) { }
fn returns(p: *Msg) -> Msg { return *p }
fn fine(const a: Msg, @inout b: Msg, c: *Msg, d: *Msg?, e: *[Msg]) { }
fn arr(p: *[Msg; 2]) { }
fn tup(p: *(Msg, i32)) { }
fn nul(p: *Msg?) { }
fn opt(p: *(Msg?)) { }
fn map(p: *{i32: Msg}) { }
fn gen(p: *Box<Msg>) { }

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: runtime_shape_by_value.k:8:8: error [SC116E]: the runtime-shaped type 'Msg' (trailing, 1 runtime field) is not yet supported
// CHECK-DAG: runtime_shape_by_value.k:9:8: error [SC116E]: the runtime-shaped type 'Holds' (trailing, 1 runtime field) is not yet supported
// CHECK-DAG: runtime_shape_by_value.k:12:20: error [SC412E]: 'Msg' has a run-time size and cannot be the payload of an enum; hold it through a pointer or in a vector '[Msg]'
// CHECK-DAG: runtime_shape_by_value.k:14:16: error [SC412E]: 'Msg' has a run-time size and cannot be a by-value parameter; hold it through a pointer or in a vector '[Msg]'
// CHECK-DAG: runtime_shape_by_value.k:15:24: error [SC412E]: 'Msg' has a run-time size and cannot be a return value; hold it through a pointer or in a vector '[Msg]'
// CHECK-DAG: runtime_shape_by_value.k:17:13: error [SC412E]: 'Msg' has a run-time size and cannot be an element of an array; hold it through a pointer or in a vector '[Msg]'
// CHECK-DAG: runtime_shape_by_value.k:18:13: error [SC412E]: 'Msg' has a run-time size and cannot be a tuple member; hold it through a pointer or in a vector '[Msg]'
// CHECK-DAG: runtime_shape_by_value.k:20:13: error [SC412E]: 'Msg' has a run-time size and cannot be the payload of a nullable; hold it through a pointer or in a vector '[Msg]'
// CHECK-DAG: runtime_shape_by_value.k:21:18: error [SC412E]: 'Msg' has a run-time size and cannot be a value of a map; hold it through a pointer or in a vector '[Msg]'
// CHECK-DAG: runtime_shape_by_value.k:22:16: error [SC412E]: 'Msg' has a run-time size and cannot be a generic argument; hold it through a pointer or in a vector '[Msg]'
