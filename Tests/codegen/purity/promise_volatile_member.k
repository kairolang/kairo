// A volatile reached through a field, an element or a pointer is volatile
// memory as a named volatile is: under both promises reading it is "read",
// assigning it is "write", once per access. A field of a volatile array
// type is named by the field; an element of an array of volatile is "a
// volatile array element". A non-volatile field of the same record is fine.

class R { var vf: volatile i32 = 0; var plain: i32 = 0 }
class Outer { var inner: R = R() }
class A { var arr: [volatile i32; 4] = [0, 0, 0, 0] }
class B { var varr: volatile [i32; 4] = [0, 0, 0, 0] }

fn field_write(x: i32) const -> i32 {
    var r = R()
    r.vf = x
    return x
}

fn field_read(x: i32) const -> i32 {
    var r = R()
    return r.vf + x
}

fn nested_read(x: i32) const -> i32 {
    var o = Outer()
    return o.inner.vf + x
}

@pure fn nested_write(x: i32) -> i32 {
    var o = Outer()
    o.inner.vf += x
    return x
}

fn elem_read(x: i32) const -> i32 {
    var a = A()
    return a.arr[1] + x
}

@pure fn elem_write(x: i32) -> i32 {
    var a = A()
    a.arr[1] = x
    return x
}

fn whole_read(x: i32) const -> i32 {
    var b = B()
    return b.varr[2] + x
}

@pure fn ptr_read(p: *volatile i32) -> i32 {
    return *p
}

fn plain_ok(x: i32) const -> i32 {
    var r = R()
    r.plain = x
    return r.plain
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: promise_volatile_member.k:14:5: error [SC200E]: 'field_write' is const, so it cannot write the volatile field 'vf'
// CHECK: promise_volatile_member.k:20:12: error [SC200E]: 'field_read' is const, so it cannot read the volatile field 'vf'
// CHECK: promise_volatile_member.k:25:12: error [SC200E]: 'nested_read' is const, so it cannot read the volatile field 'vf'
// CHECK: promise_volatile_member.k:30:5: error [SC200E]: 'nested_write' is @pure, so it cannot write the volatile field 'vf'
// CHECK: promise_volatile_member.k:36:12: error [SC200E]: 'elem_read' is const, so it cannot read a volatile array element
// CHECK: promise_volatile_member.k:41:5: error [SC200E]: 'elem_write' is @pure, so it cannot write a volatile array element
// CHECK: promise_volatile_member.k:47:12: error [SC200E]: 'whole_read' is const, so it cannot read the volatile field 'varr'
// CHECK: promise_volatile_member.k:51:12: error [SC200E]: 'ptr_read' is @pure, so it cannot read volatile memory through a pointer
