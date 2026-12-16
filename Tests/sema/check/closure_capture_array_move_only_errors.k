// A closure captures an array by copy element by element, which an element
// that cannot be copied does not allow: SC083E at the use, not a deleted
// copy constructor from the backend. An array of copyable elements, and an
// array captured by pointer, are unchanged.

fn main() -> i32 {
    var a: [string; 3] = ["a", "bb", "ccc"]
    var f = fn (i: usize) -> usize {
        return a[i].size()
    }

    var n: [i32; 2] = [1, 2]
    var g = fn () -> i32 {
        return n[1]
    }

    var p: [string; 2] = ["x", "yy"]
    var h = fn ()|*p| -> usize {
        return p->size()
    }

    return f(2) as i32 + g() + h() as i32
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: closure_capture_array_move_only_errors.k:9:16: error [SC083E]: an array is not copyable; 'a' holds elements that cannot be copied into the closure, capture it by pointer
