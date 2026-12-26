// A nullable value a generic body holds for any type of its own is no value of
// that type: a container of T, a nullable T, an associated type, a T that a
// 'requires' equates with another, and each element of a literal.

interface Source {
    type Item
    fn next(self) -> Self::Item?
}

fn <T> composite(xs: [[T]]) -> [T] {
    return xs.pop()
}

fn <T> nested(xs: [T?]) -> T? {
    return xs.pop()
}

fn <T impl Source> bounded(xs: [T]) -> T {
    return xs.pop()
}

fn <J impl Source> item(it: J) -> J::Item {
    return it.next()
}

fn <T, U> equated(xs: [U]) -> T requires __builtin_is_same<T, U>() {
    return xs.pop()
}

fn <T> in_list(xs: [T]) {
    var l: [T] = [xs.pop()]
}

fn <T> in_map(xs: [T]) {
    var m: {i32: T} = {1: xs.pop()}
}

fn <T> in_tuple(xs: [T], d: T) -> (T, T) {
    return (xs.pop(), d)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: :11:12: error [SC028E]: cannot convert '[T]?' to '[T]'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :15:12: error [SC028E]: cannot convert '(T?)?' to 'T?'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :19:12: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :23:12: error [SC028E]: cannot convert 'J::Item?' to 'J::Item'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :27:12: error [SC028E]: cannot convert 'U?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :31:19: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :35:27: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
// CHECK: :39:13: error [SC028E]: cannot convert 'T?' to 'T'; the value may be null, use '??' or 'unwrap!()'
