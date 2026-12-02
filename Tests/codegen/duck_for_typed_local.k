// In a `: type` body, a loop over a local whose type is written runs as
// any loop does, though the local's initializer is a call only the
// instance can type: the form the SC116E note for an untyped iterable
// names. A dereferenced pointer to a container and a generator value.

class H {
    pub var ms: [i32]
    pub fn H(self) {}
    pub fn all(self) -> *[i32] { return &self.ms }
    pub fn g(self) -> yield i32 { yield 3; yield 4 }
}

fn <T: type> over_ptr(h: *T) -> i32 {
    var t = 0
    var xs: *[i32] = h->all()
    for m in *xs { t += m }
    return t
}

fn <T: type> over_generator(h: *T) -> i32 {
    var t = 0
    var g: Yield<i32> = h->g()
    for const *m in g { t += *m }
    return t
}

fn main() -> i32 {
    var h = H()
    h.ms.push(1)
    h.ms.push(2)
    if over_ptr(&h) != 3 { return 1 }
    if over_generator(&h) != 7 { return 2 }
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: { %kairo -fduck-generics %s -o %t.exe 2>&1 || true; } | %FileCheck %s --allow-empty
// CHECK-NOT: error
// RUN: %t.exe
