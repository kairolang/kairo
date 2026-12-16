// A generic body is checked once, against its bounds: a value that no bound
// makes another type is refused at the definition, where it is constructed,
// initialized, assigned, returned or passed, as it is with concrete types.

class <U> Wrap {
    pub var v: U
    @move fn Wrap(self, other: Self) = default
}

class <U> Box {
    pub var v: U
    pub fn Box(self, v: U) { self.v = v }
    pub fn same(const self, const o: Box<U>) -> bool { return true }
}

struct <U> Pair { pub var v: U }
enum <U> Opt { Has { v: U }, Empty }

fn <U> build(x: U) { var h = Wrap<U>(x) }
fn <U> build_number() { var h = Wrap<U>(4) }
fn <U> build_other(x: Box<i8>) { var h = Wrap<Box<U>>(x) }
fn <U> payload(x: U) { var o = Opt<i8>::Has { v: x } }
fn <U> field(x: U) { var p = Pair<i8> { v: x } }
fn <U> assign(x: Opt<i8>) {
    var o = Opt<U>::Empty
    o = x
}
fn <U> init(x: Box<i8>) { var b: Box<U> = x }
fn <U, V> two(x: Box<V>) { var b: Box<U> = x }
fn <U> number(x: i32) -> Box<U> { return x }
fn <U> other_record(x: Pair<U>) -> Box<U> { return x }
fn <U> nested(x: Box<*i8>) -> Box<*U>? { return x }
fn <U> argument(b: Box<U>, x: Box<i8>) -> bool { return b.same(x) }

class <T> Holder {
    pub var b: Box<T>
    pub fn Holder(self, v: T) { self.b = Box<T>(v) }
    pub fn set(self, x: Box<i8>) { self.b = x }
}

extend <T> Holder<T> {
    fn reset(self, x: Box<i8>) { self.b = x }
}

fn main() -> i32 = 0

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: generic_body_never_converts.k:19:30: error [SC063E]: no matching overload for call to 'Wrap'
// CHECK: generic_body_never_converts.k:20:33: error [SC063E]: no matching overload for call to 'Wrap'
// CHECK: generic_body_never_converts.k:21:42: error [SC063E]: no matching overload for call to 'Wrap'
// CHECK: generic_body_never_converts.k:22:50: error [SC028E]: cannot convert 'U' to 'i8'
// CHECK: generic_body_never_converts.k:23:44: error [SC028E]: cannot convert 'U' to 'i8'
// CHECK: generic_body_never_converts.k:26:9: error [SC028E]: cannot convert 'Opt<i8>' to 'Opt<U>'
// CHECK: generic_body_never_converts.k:28:43: error [SC028E]: cannot convert 'Box<i8>' to 'Box<U>'
// CHECK: generic_body_never_converts.k:29:44: error [SC028E]: cannot convert 'Box<V>' to 'Box<U>'
// CHECK: generic_body_never_converts.k:30:42: error [SC028E]: cannot convert 'i32' to 'Box<U>'
// CHECK: generic_body_never_converts.k:31:52: error [SC028E]: cannot convert 'Pair<U>' to 'Box<U>'
// CHECK: generic_body_never_converts.k:32:49: error [SC028E]: cannot convert 'Box<*i8>' to 'Box<*U>?'
// CHECK: generic_body_never_converts.k:33:64: error [SC028E]: cannot convert 'Box<i8>' to 'Box<U>'
// CHECK: generic_body_never_converts.k:38:45: error [SC028E]: cannot convert 'Box<i8>' to 'Box<T>'
// CHECK: generic_body_never_converts.k:42:43: error [SC028E]: cannot convert 'Box<i8>' to 'Box<T>'
