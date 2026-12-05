// A generic body's f-string hole on a const value whose repr() or op as to
// string takes a mutable self is SC063E at the use that makes the instance,
// as the concrete hole is: a note at the hole naming its type there and one
// at the conversion. The record's own repr, an extension's repr and an op
// as alike. A const repr at a const value, and a mutable self at a value
// that is not const, are fine.

class OwnRepr {
    pub var v: i32 = 0

    fn repr(self) -> string = "own"
}

class ExtRepr {
    pub var v: i32 = 0
}

extend ExtRepr {
    pub fn repr(self) -> string = "ext"
}

class MutConv {
    pub var v: i32 = 0

    pub fn op as(self) -> string = "conv"
}

class ConstRepr {
    pub var v: i32 = 0

    pub fn repr(const self) -> string = "c"
}

fn <T> show(const x: T) -> string {
    return f"{x}"
}

fn <T> show_mut(x: T) -> string {
    return f"{x}"
}

fn main() -> i32 {
    const a  = OwnRepr()
    const b  = ExtRepr()
    const c  = MutConv()
    const d  = ConstRepr()
    var   s1 = show(a)
    var   s2 = show(b)
    var   s3 = show(c)
    var   ok = show(d) + show_mut(OwnRepr())
    var   m  = show_mut(ExtRepr()) + show_mut(MutConv())

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck --input-file=%t.out %s
// RUN: grep -c "error \[" %t.out | %FileCheck %s --check-prefix=COUNT
// COUNT: {{^}}3{{$}}

// CHECK: fstring_instance_const_conv.k:47:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'repr'
// CHECK-NEXT: fstring_instance_const_conv.k:35:15: note [I900N]: this hole is '{{.*}}', which is '{{.*}}OwnRepr{{.*}}' in 'show<{{.*}}OwnRepr>'
// CHECK-NEXT: fstring_instance_const_conv.k:11:5: note [I900N]: candidate not viable: 'repr' is not const; it cannot be called on a const object

// CHECK: fstring_instance_const_conv.k:48:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'repr'
// CHECK-NEXT: fstring_instance_const_conv.k:35:15: note [I900N]: this hole is '{{.*}}', which is '{{.*}}ExtRepr{{.*}}' in 'show<{{.*}}ExtRepr>'
// CHECK-NEXT: fstring_instance_const_conv.k:19:9: note [I900N]: candidate not viable: 'repr' is not const; it cannot be called on a const object

// CHECK: fstring_instance_const_conv.k:49:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'op as'
// CHECK-NEXT: fstring_instance_const_conv.k:35:15: note [I900N]: this hole is '{{.*}}', which is '{{.*}}MutConv{{.*}}' in 'show<{{.*}}MutConv>'
// CHECK-NEXT: fstring_instance_const_conv.k:25:9: note [I900N]: candidate not viable: 'op as' is not const; it cannot be called on a const object
