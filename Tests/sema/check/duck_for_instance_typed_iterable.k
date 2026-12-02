// A loop over a value only the instance can type (a duck call in a `: type`
// body) has no iteration protocol to lower: SC116E at the iterable, with
// the rewrite that builds in a note, never an internal error in code
// generation. A dereferenced call, a call returning a container and a call
// of a generator are each refused; the same loop over a typed local builds.

class H {
    pub var ms: [i32]
    pub fn H(self) {}
    pub fn all(self) -> *[i32] { return &self.ms }
    pub fn vals(self) -> [i32] { return self.ms }
    pub fn g(self) -> yield i32 { yield 3; yield 4 }
}

fn <T: type> deref_call(h: *T) -> i32 {
    var t = 0
    for m in *h->all() { t += m }
    return t
}

fn <T: type> value_call(h: *T) -> i32 {
    var t = 0
    for m in h->vals() { t += m }
    return t
}

fn <T: type> generator_call(h: *T) -> i32 {
    var t = 0
    for m in h->g() { t += m }
    return t
}

fn <T: type> typed_local(h: *T) -> i32 {
    var t = 0
    var xs: *[i32] = h->all()
    for m in *xs { t += m }
    return t
}

fn main() -> i32 {
    var h = H()
    return deref_call(&h) + value_call(&h) + generator_call(&h) + typed_local(&h)
}

// --- lit wiring ---
// RUN: { %kairo -fduck-generics --type-check-only %s 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo -fduck-generics %s -o %t.exe 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: I003E
// CHECK-NOT: error
// CHECK: duck_for_instance_typed_iterable.k:17:14: error [SC116E]: a loop over a value only the instance can type is not yet supported
// CHECK-NEXT: duck_for_instance_typed_iterable.k:17:14: note [{{[A-Z0-9]+}}]: declare a local of the iterable's type ('var xs: *[T] = ...') and loop over it
// CHECK-NOT: error
// CHECK: duck_for_instance_typed_iterable.k:23:14: error [SC116E]: a loop over a value only the instance can type is not yet supported
// CHECK-NOT: error
// CHECK: duck_for_instance_typed_iterable.k:29:14: error [SC116E]: a loop over a value only the instance can type is not yet supported
// CHECK-NOT: error
// CHECK-NOT: I003E
