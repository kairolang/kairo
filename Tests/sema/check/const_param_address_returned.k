// A `const` parameter of a scalar or pointer type is the function's own
// copy, so its address dangles once the function returns: returning it,
// directly, through a local or captured by pointer, is an error. A `const`
// record is the caller's object and its address may be returned.

struct S {
    var n: i32 = 1
}

fn scalar(const n: i32) -> *const i32 {
    return &n
}

fn through_local(const n: i32) -> *const i32 {
    var *p = &n
    return p
}

fn pointer(const q: *i32) -> *const *i32 {
    return &q
}

fn captured(const n: i32) -> fn() -> i32 {
    return fn ()|const *n| -> i32 { return *n }
}

fn ok_record(const s: S) -> *const i32 {
    return const &s.n
}

fn ok_plain_copy(const n: i32) -> i32 {
    var *p = &n
    return *p
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: const_param_address_returned.k:11:12: error [SC484E]: a pointer that borrows 'n' is returned from the function, but 'n' is destroyed when the function returns
// CHECK-NEXT: const_param_address_returned.k:11:13: note [I900N]: the pointer borrows 'n' here
// CHECK: const_param_address_returned.k:16:12: error [SC484E]: a pointer that borrows 'n' is returned from the function, but 'n' is destroyed when the function returns
// CHECK: const_param_address_returned.k:20:12: error [SC484E]: a pointer that borrows 'q' is returned from the function, but 'q' is destroyed when the function returns
// CHECK: const_param_address_returned.k:24:12: error [SC484E]: a closure that captures 'n' by pointer is returned from the function, but 'n' is destroyed when the function returns
