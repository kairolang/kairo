// A zero-sized value is accepted for a `void` parameter; `void` itself stays
// distinct, so the same value is no `void` initializer (BAD). A function
// with a `void` parameter keeps its lints on the body as written: SC224W
// once, at the parameter, when the body never mutates it, and not when it
// does.

struct Marker { }

class Big {
    var xs: [i32]
    fn Big(self) { self.xs = [] }
    @copy fn Big(self, const o: Self) { self.xs = o.xs.copy() }
    fn push(self, x: i32) { self.xs.push(x) }
    fn size(const self) -> usize { return self.xs.size() }
}

fn keep(a: void, b: Big) -> usize {
    return b.size()
}

fn change(a: void, b: Big) -> usize {
    b.push(1)
    return b.size()
}

fn use(const b: Big) -> usize {
    var m = Marker {}
    var f: fn(void, Big) -> usize = keep
    return keep(m, b) + change(Marker {}, b) + f(m, b)
}

eval if defined!(BAD) {
    fn bad() -> void {
        var v: void = Marker {}
    }
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo %s --type-check-only -DBAD 2>&1 || true; } | %FileCheck %s --check-prefix=BAD
// CHECK: void_param_zst_arg.k:17:18: warning [SC224W]: parameter 'b' is never mutated
// CHECK-NOT: SC224W
// CHECK-NOT: error
// BAD: void_param_zst_arg.k:34:23: error [SC028E]: cannot convert 'Marker' to 'void'
