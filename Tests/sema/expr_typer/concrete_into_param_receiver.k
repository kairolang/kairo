// A method's parameter is read at its receiver's own arguments. In a
// generic body a receiver whose argument is a checked parameter of that
// body (`self` and any `Cell<T>` in `class <T> Cell`, a `Cell<U>` in
// `fn <U>`) gives the method a checked-parameter slot, and a concrete value
// there is refused at the definition, as for a free call `put<T>(5)`. The
// value is never allowed to decide the receiver's argument: `self.put(5)`
// is not a call of `put` at i32. A method's own parameter still deduces,
// and a concrete or `: type` receiver is unchanged.

class <T> Cell {
    fn put(self, x: T) { }

    fn <M> take(self, x: M) { }

    fn literal_on_self(self) {
        self.put(5)
    }
// DIAG: concrete_into_param_receiver.k:[[@LINE-2]]:18: error [SC028E]: cannot convert 'i32' to 'T'

    fn value_on_self(self) {
        var i: i32 = 3
        self.put(i)
    }
// DIAG: concrete_into_param_receiver.k:[[@LINE-2]]:18: error [SC028E]: cannot convert 'i32' to 'T'

    fn literal_on_other(self, d: Cell<T>) {
        d.put(7)
    }
// DIAG: concrete_into_param_receiver.k:[[@LINE-2]]:15: error [SC028E]: cannot convert 'i32' to 'T'

    fn literal_through_arrow(self, c: *Cell<T>) {
        c->put(6)
    }
// DIAG: concrete_into_param_receiver.k:[[@LINE-2]]:16: error [SC028E]: cannot convert 'i32' to 'T'

    // --- still accepted ----------------------------------------------------

    // `x` is a T already.
    fn param_value(self, x: T) {
        self.put(x)
    }

    // M is take's own, and the call deduces it.
    fn own_param(self) {
        self.take(5)
    }
}

// The receiver's argument is the caller's U.
fn <U> through_free(c: Cell<U>) {
    c.put(9)
}
// DIAG: concrete_into_param_receiver.k:[[@LINE-2]]:11: error [SC028E]: cannot convert 'i32' to 'U'

// A concrete receiver: T is i32, and the literal takes it.
fn concrete_receiver(c: Cell<i32>) {
    c.put(4)
}

// A `: type` parameter is each instance's question.
class <T: type> Duck {
    fn put(self, x: T) { }

    fn fill(self) {
        self.put(5)
    }
}

fn main() -> i32 {
    return 0
}

// RUN: { %kairo -fduck-generics %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not=error
