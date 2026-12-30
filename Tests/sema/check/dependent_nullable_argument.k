// A nullable value with no name is no argument for a parameter that is its
// value type in every instance: not for a function called with written type
// arguments, nor for a generic record's method, constructor or operator.

class <T> Bag {
    pub var last: T
    pub var many: [T]
    fn Bag(self, v: T) {
        self.last = v
    }

    fn put(self, v: T) { }

    fn refill(self) {
        self.put(self.many.pop())
    }

    fn op +(self, v: T) -> i32 {
        return 1
    }

    fn op ==(self, v: T) -> bool {
        return true
    }

    fn op [](self, v: T) -> i32 {
        return 1
    }
}

fn <T> take(x: T) { }

fn <T> written(xs: [T]) {
    take<T>(xs.pop())
}

fn <T> method(xs: [T], b: Bag<T>) {
    b.put(xs.pop())
}

fn <T> pushed(xs: [T], ys: [T]) {
    ys.push(xs.pop())
}

fn <T> built(xs: [T]) {
    var b = Bag<T>(xs.pop())
}

fn <T> added(xs: [T], b: Bag<T>) -> i32 {
    return b + xs.pop()
}

fn <T> compared(xs: [T], b: Bag<T>) -> bool {
    return b == xs.pop()
}

fn <T> indexed(xs: [T], b: Bag<T>) -> i32 {
    return b[xs.pop()]
}

fn <T> through_value(xs: [T], f: fn(T) -> i32) -> i32 {
    return f(xs.pop())
}

// The parameter takes the nullable.
fn <T> deduced(xs: [T]) {
    take(xs.pop())
}

fn <T> of_nullable(xs: [T], b: Bag<T?>, ys: [T?]) -> bool {
    b.put(xs.pop())
    ys.push(xs.pop())
    var c = Bag<T?>(xs.pop())
    return b == xs.pop()
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: :15:18: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :34:13: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :38:11: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :42:13: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :46:20: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :50:16: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :54:17: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :58:14: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :62:14: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
