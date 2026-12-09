// A `@layout(c)` struct keeps its declared order, so it crosses an
// `ffi "c"` signature by value, through a pointer and as the result with
// no SC394E, where the same fields without the attribute are reordered and
// refused.

@layout(c) struct Sample { var tag: u8; var value: u64; var flags: u8 }
struct Loose { var tag: u8; var value: u64; var flags: u8 }

ffi "c" fn by_value(s: Sample) -> i32
ffi "c" fn by_pointer(s: *Sample, n: i32) -> i32
ffi "c" fn returned() -> Sample

ffi "c" {
    fn in_block(s: unsafe *const Sample?) -> i32
}

ffi "c" fn loose(s: Loose) -> i32

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -A OPT003W 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: layout_c_ffi_signature.k:17:21: error [SC394E]: 'Loose' stores its fields in another order than it declares them
// CHECK: layout_c_ffi_signature.k:7:8: note [SC394N]: 'Loose' is declared here
