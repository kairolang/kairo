// An f-string hole prints a value through the interface `Repr`, else through
// `ToString`: a `repr` or an `op as` to string whose `self` is not const does
// not fit it, which is SC162E at the hole, with a note at the method, whether
// the method is the record's own or an extension's, and whether the value is
// const or not. A `const self` one formats through it. `{x:?}` never reads `op as`, so a const
// value with only a mutable `op as` prints its address there.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error

class OwnRepr {
    pub var v: i32 = 0

    fn OwnRepr(self, v: i32) {
        self.v = v
    }

    // CHECK-DAG: fstring_const_repr.k:[[@LINE+1]]:{{[0-9]+}}: note [I900N]: 'repr' is declared here, with a signature other than the requirement's
    pub fn repr(self) -> string = "own"
}

class ExtRepr {
    pub var v: i32 = 0

    fn ExtRepr(self, v: i32) {
        self.v = v
    }
}

extend ExtRepr {
    // CHECK-DAG: fstring_const_repr.k:[[@LINE+1]]:{{[0-9]+}}: note [I900N]: 'repr' is declared here, with a signature other than the requirement's
    pub fn repr(self) -> string = "ext"
}

class MutConv {
    pub var v: i32 = 0

    fn MutConv(self, v: i32) {
        self.v = v
    }

    // CHECK-DAG: fstring_const_repr.k:[[@LINE+1]]:{{[0-9]+}}: note [I900N]: 'op as' is declared here, with a signature other than the requirement's
    pub fn op as(self) -> string = "conv"
}

class ConstRepr {
    pub var v: i32 = 0

    fn ConstRepr(self, v: i32) {
        self.v = v
    }

    pub fn repr(const self) -> string = "const"
}

fn bad() -> string {
    const a = OwnRepr(1)
    const b = ExtRepr(2)
    const c = MutConv(3)
    // CHECK-DAG: fstring_const_repr.k:[[@LINE+1]]:{{[0-9]+}}: error [SC162E]: 'OwnRepr' does not conform to 'Repr': no member 'repr' with the requirement's signature
    var s = f"{a}"
    // CHECK-DAG: fstring_const_repr.k:[[@LINE+1]]:{{[0-9]+}}: error [SC162E]: 'ExtRepr' does not conform to 'Repr': no member 'repr' with the requirement's signature
    s += f"{b}"
    // CHECK-DAG: fstring_const_repr.k:[[@LINE+1]]:{{[0-9]+}}: error [SC162E]: 'MutConv' does not conform to 'ToString': no member 'op as' with the requirement's signature
    s += f"{c}"
    return s
}

fn good() -> string {
    const d = ConstRepr(4)
    var e   = OwnRepr(5)
    var f   = ExtRepr(6)
    const g = MutConv(7)
    // CHECK-DAG: fstring_const_repr.k:[[@LINE+2]]:{{[0-9]+}}: error [SC162E]: 'OwnRepr' does not conform to 'Repr': no member 'repr' with the requirement's signature
    // CHECK-DAG: fstring_const_repr.k:[[@LINE+1]]:{{[0-9]+}}: error [SC162E]: 'ExtRepr' does not conform to 'Repr': no member 'repr' with the requirement's signature
    return f"{d}{e}{f}{g:?}"
}
