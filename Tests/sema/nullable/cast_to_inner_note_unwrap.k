// A cast from `T?` to `T` has nothing to produce for null (SC029E). The note
// names the two spellings that do: a fallback with `??`, or `unwrap!(x)`.

fn f(a: i32?) -> i32 {
    return a as i32
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: cast_to_inner_note_unwrap.k:5:12: error [SC029E]: cannot cast 'i32?' to 'i32'; a cast cannot fabricate a value for null
// CHECK-NEXT: cast_to_inner_note_unwrap.k:5:12: note [I900N]: use 'x ?? default' to supply a fallback, or 'unwrap!(x)' to assert non-null
// CHECK-NOT: 'x!'
