// An assignment or a step of a volatile local is a write, under both
// promises: it is reported as "write the volatile", once, and its target is
// not also reported as a read. Reading a volatile local is still a read. In
// a const function an assignment through a C++ reference field is reported
// as that write, not as the read of the field.

ffi "c++" import "inputs/ref_field.hh"

fn vol_assign(x: i32) const -> i32 {
    var v: volatile i32 = 0
    v = x
    return x
}
@pure fn pure_vol_compound(x: i32) -> i32 {
    var v: volatile i32 = 0
    v += x
    return x
}
fn vol_step(x: i32) const -> i32 {
    var v: volatile i32 = 0
    ++v
    return x
}
fn vol_read(x: i32) const -> i32 {
    var v: volatile i32 = x
    return v
}
fn const_set_ref(p: Probe, v: i32) const -> i32 {
    p.ref = v
    return v
}

fn main() -> i32 { return 0 }

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: promise_write_wording.k:11:5: error [SC200E]: 'vol_assign' is const, so it cannot write the volatile 'v'
// CHECK: promise_write_wording.k:16:5: error [SC200E]: 'pure_vol_compound' is @pure, so it cannot write the volatile 'v'
// CHECK: promise_write_wording.k:21:5: error [SC200E]: 'vol_step' is const, so it cannot write the volatile 'v'
// CHECK: promise_write_wording.k:26:12: error [SC200E]: 'vol_read' is const, so it cannot read the volatile 'v'
// CHECK: promise_write_wording.k:29:5: error [SC200E]: 'const_set_ref' is const, so it cannot assign through a C++ reference
