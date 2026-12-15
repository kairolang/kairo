// @try_resize_in_place is not an allocation attribute: an in-place resize
// is @resize_in_place, which returns false when the block cannot grow.

fn main() -> i32 {
    unsafe {
        var unsafe *q = @alloc(size: 16, align: 8)
        @try_resize_in_place(size: 16, new_size: 32, align: 8) q
        var grew = @resize_in_place(size: 16, new_size: 32, align: 8) q
        @free(size: if grew => 32 else => 16, align: 8) q
    }

    return 0
}

// CHECK: try_resize_in_place_removed.k:7:9: error [{{[A-Z0-9]+}}]: {{.*}}'@try_resize_in_place'

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s
