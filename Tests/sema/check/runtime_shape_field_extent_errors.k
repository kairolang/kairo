// A field's run-time length is read from the object it sizes, so it may
// name only integer instance fields declared before it, and compile-time
// values (SC411E at the first other name, with a note at its declaration).
var g_len: usize = 3

fn count() -> usize { return 2 }

struct Later { var data: [u8; len]; var len: usize }
struct NotInt { var f: f64; var data: [u8; f] }
struct Global { var n: u8; var data: [u8; g_len] }
struct Call { var n: u8; var data: [u8; count()] }
struct Static { static s: usize = 1; var data: [u8; s] }

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: runtime_shape_field_extent_errors.k:8:31: error [SC411E]: the length of 'data' can name only integer fields declared before it; 'len' is not one
// CHECK-DAG: runtime_shape_field_extent_errors.k:8:41: note [SC411N]: 'len' is declared here
// CHECK-DAG: runtime_shape_field_extent_errors.k:9:44: error [SC411E]: the length of 'data' can name only integer fields declared before it; 'f' is not one
// CHECK-DAG: runtime_shape_field_extent_errors.k:10:43: error [SC411E]: the length of 'data' can name only integer fields declared before it; 'g_len' is not one
// CHECK-DAG: runtime_shape_field_extent_errors.k:11:41: error [SC411E]: the length of 'data' can name only integer fields declared before it; 'count' is not one
// CHECK-DAG: runtime_shape_field_extent_errors.k:12:53: error [SC411E]: the length of 'data' can name only integer fields declared before it; 's' is not one
