// An f-string hole calls the record's `repr()` (or its `op as` to string) on
// the value, as `x.repr()` would: on a const value a conversion whose `self`
// is not const is SC063E at the hole, with a note at the method, whether the
// method is the record's own or an extension's. A `const self` one, and a
// mutable value, format through it. `{x:?}` never reads `op as`, so a const
// value with only a mutable `op as` prints its address there.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error

class OwnRepr {
    pub var v: i32 = 0

    fn OwnRepr(self, v: i32) {
        self.v = v
    }

    // CHECK-DAG: fstring_const_repr.k:[[@LINE+1]]:{{[0-9]+}}: note [I900N]: candidate not viable: 'repr' is not const; it cannot be called on a const object
    pub fn repr(self) -> string = "own"
}

class ExtRepr {
    pub var v: i32 = 0

    fn ExtRepr(self, v: i32) {
        self.v = v
    }
}

extend ExtRepr {
    // CHECK-DAG: fstring_const_repr.k:[[@LINE+1]]:{{[0-9]+}}: note [I900N]: candidate not viable: 'repr' is not const; it cannot be called on a const object
    pub fn repr(self) -> string = "ext"
}

class MutConv {
    pub var v: i32 = 0

    fn MutConv(self, v: i32) {
        self.v = v
    }

    // CHECK-DAG: fstring_const_repr.k:[[@LINE+1]]:{{[0-9]+}}: note [I900N]: candidate not viable: 'op as' is not const; it cannot be called on a const object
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
    // CHECK-DAG: fstring_const_repr.k:[[@LINE+1]]:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'repr'
    var s = f"{a}"
    // CHECK-DAG: fstring_const_repr.k:[[@LINE+1]]:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'repr'
    s += f"{b}"
    // CHECK-DAG: fstring_const_repr.k:[[@LINE+1]]:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'op as'
    s += f"{c}"
    return s
}

fn good() -> string {
    const d = ConstRepr(4)
    var e   = OwnRepr(5)
    var f   = ExtRepr(6)
    const g = MutConv(7)
    return f"{d}{e}{f}{g:?}"
}
