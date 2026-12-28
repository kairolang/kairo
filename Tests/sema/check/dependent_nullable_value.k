// A nullable value with no name, a call's result, is no value of its type in
// a generic body, as in any other: the error is at the definition, in every
// position that takes a value, with or without an instance.

class <T> Bag {
    pub var last: T
    fn Bag(self, xs: [T]) {
        self.last = xs.pop()
    }
}

struct <T> Pair {
    var a: T
}

struct <T> Preset {
    var v: T = none<T>()
}

enum <T> Slot {
    Full { v: T },
    Empty,
}

fn <T> maybe(x: T) -> T? {
    return x
}

fn <T> none() -> T? {
    return null
}

fn <T> returned(xs: [T]) -> T {
    return xs.pop()
}

fn <T> from_call(x: T) -> T {
    return maybe<T>(x)
}

fn <T> expression(xs: [T]) -> T = xs.pop()

fn <T> initialized(xs: [T]) {
    var y: T = xs.pop()
}

fn <T> assigned(xs: [T], d: T) {
    var y = d
    y = xs.pop()
}

fn <T> stored(xs: [T], m: {string: T}) {
    m["a"] = xs.pop()
}

fn <T> defaulted(d: T = none<T>()) { }

fn <T> in_field(xs: [T]) {
    var p = Pair<T> { a: xs.pop() }
}

fn <T> in_payload(xs: [T]) {
    var s = Slot<T>::Full { v: xs.pop() }
}

fn <T> yielded(xs: [T]) -> yield T {
    yield xs.pop()
}

fn <T> yielded_place(x: T?) -> yield T {
    yield x
}

fn <T> in_closure() {
    var g = fn (ys: [T]) -> T { return ys.pop() }
}

fn <T> by_arm(xs: [T], d: T, c: bool) -> T {
    return if c => xs.pop() else => d
}

fn <T> by_case(xs: [T], d: T, k: i32) -> T {
    return match k {
        case 1 => xs.pop()
        default => d
    }
}

fn main() -> i32 {
    return returned([1, 2])
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: :8:21: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :17:16: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :34:12: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :38:12: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :41:35: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :44:16: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :49:9: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :53:14: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :56:25: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :59:26: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :63:32: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :67:11: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :71:11: error [SC265E]: 'x' may be null here
// CHECK: :75:40: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :79:12: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :83:12: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
