// A struct or union has no virtual methods, so `virtual` or `override` on a
// constructor or operator in its body is S112E, with a fix-it that removes
// the keyword. The member is kept without it: no table pointer is added, so
// the struct stays its fields, braces still build it and `@layout(c)` has
// nothing more to say.

@layout(c)
struct V {
    var x: i32

    virtual fn op + (const self, o: i32) -> i32 { return self.x + o }
}

struct W {
    var x: i32

    override fn op - (const self, o: i32) -> i32 { return self.x - o }
}

union U {
    var a: i32
    var b: f32

    virtual fn U(self) { self.a = 0 }
}

// a class keeps them
class C {
    virtual fn op + (const self, o: i32) -> i32 { return o }
}

fn main() -> i32 {
    var v = V { x: 1 }
    return v + 2
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: struct_virtual_member.k:11:5: error [S112E]: a struct member cannot be 'virtual': a struct has no virtual methods
// CHECK-NEXT: fix-it:"{{.*}}struct_virtual_member.k":{11:5-11:12}:""
// CHECK: struct_virtual_member.k:17:5: error [S112E]: a struct member cannot be 'override': a struct has no virtual methods
// CHECK-NEXT: fix-it:"{{.*}}struct_virtual_member.k":{17:5-17:13}:""
// CHECK: struct_virtual_member.k:24:5: error [S112E]: a union member cannot be 'virtual': a union has no virtual methods
// CHECK-NEXT: fix-it:"{{.*}}struct_virtual_member.k":{24:5-24:12}:""
