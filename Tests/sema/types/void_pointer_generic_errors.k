// A pointer that reaches `void` through a generic is the opaque pointer a
// written `*void` is: where its pointee is `void`, a dereference or a step
// stays an error, as for any pointer to `void`.

fn <T> nul() -> unsafe *T {
    return &null
}

fn <T> pass(p: *T) -> *T {
    return p
}

fn main() -> i32 {
    var        u: void
    var        *p      = pass(&u)
    var unsafe *q      = nul<void>()
    var        a       = *p
    var        b       = *pass<void>(&u)
    unsafe {
        var c = *q
        var d = q + 1
    }

    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: void_pointer_generic_errors.k:17:26: error [SC070E]: cannot dereference '*void'
// CHECK: void_pointer_generic_errors.k:18:26: error [SC070E]: cannot dereference '*void'
// CHECK: void_pointer_generic_errors.k:20:17: error [SC070E]: cannot dereference '*void'
// CHECK: void_pointer_generic_errors.k:21:17: error [SC067E]: pointer arithmetic moves in units of the pointee
