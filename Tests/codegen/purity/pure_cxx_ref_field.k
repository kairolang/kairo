// A field of an imported C++ record that is a reference names the object it
// refers to, in a by-value copy of the record and in a local copy of that.
// A @pure function writes no memory outside its own locals: it may not
// assign through the field, and `&q.ref` (an element of a referenced array,
// a reference field of a nested record) is not the address of a local for
// `__builtin_copy`. A const function may not read through the field. A plain
// field of a local copy is the function's own storage, and reading through
// the field is pure.

ffi "c++" import "inputs/ref_field.hh"

@pure fn set_ref(p: Probe, v: i32) -> i32 {
    p.ref = v
    return v
}
@pure fn set_elem(s: Span2, v: i32) -> i32 {
    s.arr[1] = v
    return v
}
@pure fn copy_ref(p: Probe, v: i32) -> i32 {
    var q = p
    unsafe { __builtin_copy(&q.ref as unsafe *u8, &v as unsafe *const u8, 4) }
    return v
}
@pure fn copy_elem(s: Span2, v: i32) -> i32 {
    var q = s
    unsafe { __builtin_copy(&q.arr[1] as unsafe *u8, &v as unsafe *const u8, 4) }
    return v
}
@pure fn copy_nested(o: Nest, v: i32) -> i32 {
    var q = o
    unsafe { __builtin_copy(&q.p.ref as unsafe *u8, &v as unsafe *const u8, 4) }
    return v
}
fn read_ref(p: Probe) const -> i32 { return p.ref }

@pure fn copy_plain(p: Probe, v: i32) -> i32 {
    var q = p
    unsafe { __builtin_copy(&q.bias as unsafe *u8, &v as unsafe *const u8, 4) }
    return q.bias
}
@pure fn copy_nested_plain(o: Nest, v: i32) -> i32 {
    var q = o
    unsafe { __builtin_copy(&q.p.bias as unsafe *u8, &v as unsafe *const u8, 4) }
    return q.p.bias
}
@pure fn pure_read(p: Probe) -> i32 { return p.ref + p.bias }
fn const_plain(p: Probe) const -> i32 { return p.bias }

fn main() -> i32 { return 0 }

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: pure_cxx_ref_field.k:13:{{[0-9]+}}: error [SC200E]: 'set_ref' is @pure, so it cannot assign through a C++ reference
// CHECK: pure_cxx_ref_field.k:17:{{[0-9]+}}: error [SC200E]: 'set_elem' is @pure, so it cannot assign through a C++ reference
// CHECK: pure_cxx_ref_field.k:22:{{[0-9]+}}: error [SC200E]: 'copy_ref' is @pure, so it cannot call '__builtin_copy'
// CHECK: pure_cxx_ref_field.k:27:{{[0-9]+}}: error [SC200E]: 'copy_elem' is @pure, so it cannot call '__builtin_copy'
// CHECK: pure_cxx_ref_field.k:32:{{[0-9]+}}: error [SC200E]: 'copy_nested' is @pure, so it cannot call '__builtin_copy'
// CHECK: pure_cxx_ref_field.k:35:{{[0-9]+}}: error [SC200E]: 'read_ref' is const, so it cannot read through a C++ reference
