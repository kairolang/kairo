// An attribute argument can be a type, so the name of a primitive type is one:
// `in: i32` parses as `in: I32` does and reaches the allocator bound, and a
// declaration attribute's argument list takes it too (the attribute's own
// argument error, not "expected expression").

class Box {
    pub var v: i32
    pub fn Box(self, v: i32) { self.v = v }
}

@deprecated(i32)
fn dep() {}

fn use(p: *Box, q: unsafe *u8) {
    var unsafe *a = @alloc(size: 8, align: 8, in: i32)
    var *b = @create(in: u8) Box(1)
    @destroy(in: bool) p
    @free(size: 8, align: 8, in: usize) q
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: attr_arg_primitive_type.k:11:13: error [SC144E]: '@deprecated' takes no argument or one string literal, the message
// CHECK: attr_arg_primitive_type.k:15:21: error [SC162E]: 'i32' does not conform to 'Allocator'
// CHECK: attr_arg_primitive_type.k:16:14: error [SC162E]: 'u8' does not conform to 'Allocator'
// CHECK: attr_arg_primitive_type.k:17:5: error [SC162E]: 'bool' does not conform to 'Allocator'
// CHECK: attr_arg_primitive_type.k:18:5: error [SC162E]: 'usize' does not conform to 'Allocator'

// An ordinary call's argument is still a value: a primitive's name there is
// not an expression.
// RUN: echo 'fn take(x: i32) {} fn g() { take(i32) }' > %t.call.k
// RUN: { %kairo %t.call.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=CALL --implicit-check-not="error ["
// CALL: call.k:1:34: error [S052E]: expected expression, found 'i32'
