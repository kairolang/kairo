// A record template with partial and explicit specializations: every
// instance is laid out from the body selected for it, the primary's
// fields for `S<Marker, i8>`, the partial's own for `S<i32, Marker>` and
// `S<i32, u8>`, the explicit spec's for `S<u8, u8>`. A field typed by a
// parameter holds no byte where its argument is zero-sized, in the primary
// and in the partial alike, and the instances' offsets agree with the
// backend's (the per-instance offset checks name the selected body's
// fields).

struct Marker { }
class <T, U> S {
    pub var a: T
    pub var n: i32
    fn S(self, a: T, n: i32) { self.a = a; self.n = n }
    pub fn tag(const self) -> i32 = self.n
}
class <U> S<i32, U> {
    pub var u: U
    pub var k: i64
    fn S(self, u: U, k: i64) { self.u = u; self.k = k }
    pub fn tag(const self) -> i32 = self.k as i32
}
class <> S<u8, u8> {
    pub var b: u8 = 3
    pub fn tag(const self) -> i32 = self.b
}
class Holder {
    pub var x: u8 = 1
    pub var s: S<i32, Marker>
    pub var y: u8 = 2
    fn Holder(self, k: i64) { self.s = S<i32, Marker>(Marker {}, k) }
}

fn <T, U> tag_of(s: *S<T, U>) -> i32 = s->tag()
fn <R> off(const r: R, f: usize) -> usize = f - (&r as usize)

fn main() -> i32 {
    if sizeof S<Marker, i8> != 4 { return 1 }
    if sizeof S<i32, Marker> != 8 { return 2 }
    if sizeof S<i32, u8> != 16 { return 3 }
    if sizeof S<u8, u8> != 1 { return 4 }
    if sizeof Holder != 24 { return 5 }
    var qk = offsetof S<i32, Marker>.k
    var rk = offsetof S<i32, u8>.k
    if qk != 0 { return 6 }
    if rk != 8 { return 7 }

    var p = S<Marker, i8>(Marker {}, 5)
    var q = S<i32, Marker>(Marker {}, 6)
    var r = S<i32, u8>(1, 7)
    var e = S<u8, u8>()
    if tag_of(&p) != 5 || tag_of(&q) != 6 || tag_of(&r) != 7 || tag_of(&e) != 3 { return 8 }
    if off(q, &q.k as usize) != qk { return 9 }
    if off(r, &r.k as usize) != rk { return 10 }

    var h = Holder(9)
    h.s.k += 1
    if h.s.k != 10 || h.x != 1 || h.y != 2 { return 11 }
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX-NOT: error
// CXX: template class{{ ?}}::{{.*}}::S<signed int, {{ ?}}::{{.*}}::Marker>;
// CXX-NEXT: static_assert(__builtin_offsetof({{ ?}}::{{.*}}::S<signed int, {{ ?}}::{{.*}}::Marker>, u) +
// CXX-NOT: S<signed int, {{ ?}}::{{.*}}::Marker>, a)
// CXX-NOT: error
