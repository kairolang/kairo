// The SliceIter bounds first_ptr and end_ptr belong to the builtin library;
// code outside it reads what is left through as_slice().

fn main() -> i32 {
    var v: [i32] = [1, 2, 3]
    var it       = v.iter()
    if it.first_ptr() == it.end_ptr() {
        return 1
    }

    return it.as_slice().size() as i32
}

// CHECK: slice_iter_ptr_access.k:7:{{[0-9]+}}: error [{{[A-Z0-9]+}}]: {{.*}}first_ptr
// CHECK: slice_iter_ptr_access.k:7:{{[0-9]+}}: error [{{[A-Z0-9]+}}]: {{.*}}end_ptr

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s
