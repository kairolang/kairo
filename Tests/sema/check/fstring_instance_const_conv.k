// A generic body's f-string hole on a value whose repr() or op as to string
// takes a mutable self is SC162E at the use that makes the instance, as
// the concrete hole is: a note at the hole naming its type there and one at
// the method. The record's own repr, an extension's repr and an op as alike,
// at a const value and at one that is not. A repr that takes a const self
// is fine.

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
// COUNT: {{^}}6{{$}}

// CHECK: fstring_instance_const_conv.k:47:{{[0-9]+}}: error [SC162E]: 'OwnRepr' does not conform to 'Repr': no member 'repr' with the requirement's signature
// CHECK: fstring_instance_const_conv.k:35:15: note [I900N]: this hole is '{{.*}}', which is '{{.*}}OwnRepr{{.*}}' in 'show<{{.*}}OwnRepr>'
// CHECK: fstring_instance_const_conv.k:11:8: note [I900N]: 'repr' is declared here, with a signature other than the requirement's

// CHECK: fstring_instance_const_conv.k:48:{{[0-9]+}}: error [SC162E]: 'ExtRepr' does not conform to 'Repr': no member 'repr' with the requirement's signature
// CHECK: fstring_instance_const_conv.k:35:15: note [I900N]: this hole is '{{.*}}', which is '{{.*}}ExtRepr{{.*}}' in 'show<{{.*}}ExtRepr>'
// CHECK: fstring_instance_const_conv.k:19:12: note [I900N]: 'repr' is declared here, with a signature other than the requirement's

// CHECK: fstring_instance_const_conv.k:49:{{[0-9]+}}: error [SC162E]: 'MutConv' does not conform to 'ToString': no member 'op as' with the requirement's signature
// CHECK: fstring_instance_const_conv.k:35:15: note [I900N]: this hole is '{{.*}}', which is '{{.*}}MutConv{{.*}}' in 'show<{{.*}}MutConv>'
// CHECK: fstring_instance_const_conv.k:25:15: note [I900N]: 'op as' is declared here, with a signature other than the requirement's
