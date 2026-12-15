// The functions behind the allocation attributes belong to the builtin
// library: a file outside it writes the attribute, and a call of the
// function by name is refused even where it is imported.

import builtin::alloc_raw::alloc_raw
import builtin::base::alloc::free_raw

fn main() -> i32 {
    unsafe {
        var unsafe *p = alloc_raw(16, 8)
        free_raw(p, 16, 8)
        var unsafe *q = @alloc(size: 16, align: 8)
        q = @resize(size: 16, new_size: 32, align: 8) q
        @free(size: 32, align: 8) q
    }

    return 0
}

// CHECK: forms_not_public.k:10:25: error [R047E]: 'alloc_raw' is imported but is declared protected: visible only in the files of its module
// CHECK: forms_not_public.k:11:9: error [R047E]: 'free_raw' is imported but is declared protected: visible only in the files of its module

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
