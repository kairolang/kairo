// C reads a struct's fields in declared order, so a struct the compiler
// stores in another order cannot be a parameter or the return of an
// `ffi "c"` function, by value or through a pointer (SC394E). The fix-it
// puts `@layout(declared)` on the struct. A struct that keeps its order
// (`@layout(declared)`, `ffi "c"`, or one no order makes smaller) passes,
// and so does a Kairo function that takes the reordered struct.

struct Sample { var tag: u8; var value: u64; var flags: u8 }

@layout(declared) struct Kept { var tag: u8; var value: u64; var flags: u8 }

ffi "c" struct CSide { var tag: u8; var value: u64; var flags: u8 }

struct Even { var a: u64; var b: u64 }

ffi "c" fn by_value(s: Sample) -> i32

ffi "c" fn by_pointer(s: *Sample, n: i32) -> i32

ffi "c" fn returned() -> Sample

ffi "c" {
    fn in_block(s: unsafe *const Sample?) -> i32
}

ffi "c" fn kept(k: Kept, c: *CSide, e: Even) -> i32

fn kairo_side(s: Sample) -> u8 { return s.tag }

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -A OPT003W 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: field_order_ffi_c_signature.k:16:24: error [SC394E]: 'Sample' stores its fields in another order than it declares them, so it cannot cross an 'ffi "c"' signature: C reads them in declared order
// CHECK-NEXT: fix-it:"{{.*}}field_order_ffi_c_signature.k":{8:1-8:1}:"@layout(declared) "
// CHECK-NEXT: field_order_ffi_c_signature.k:8:8: note [SC394N]: 'Sample' is declared here, and its fields are reordered to leave less padding
// CHECK: field_order_ffi_c_signature.k:18:26: error [SC394E]: 'Sample' stores its fields
// CHECK: field_order_ffi_c_signature.k:20:26: error [SC394E]: 'Sample' stores its fields
// CHECK: field_order_ffi_c_signature.k:23:{{[0-9]+}}: error [SC394E]: 'Sample' stores its fields
