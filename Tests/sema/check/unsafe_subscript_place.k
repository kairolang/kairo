// `unsafe v[i]`, the prefix written directly on a subscript, is the place
// `v[i]` is, on whichever form its use takes. Its address is taken where a
// `*const T` is the target and by `const &`, which read through the read
// form, as `&v[i]` does there. A builtin array's element and an element
// reached through an unsafe pointer are written and addressed through the
// prefix too.
//
// The prefix does not hide the subscript from the move check: storing one
// element of a move-only type into another is refused, as it is without
// the prefix.

class Split {
    pub var a: [i32; 4] = [1, 2, 3, 4]
    fn op [] (const self, i: usize) -> *const i32 { return &self.a[i] }
    fn op []= (self, i: usize) -> *i32 { return &self.a[i] }
    fn op [] (const self, i: usize) unsafe -> *const i32 { return &self.a[i] }
    fn op []= (self, i: usize) unsafe -> *i32 { return &self.a[i] }
    fn peek(const self, i: usize) -> *const i32 { return &unsafe self[i] }
}

class One {
    pub var a: [i32; 4] = [1, 2, 3, 4]
    fn op [] (self, i: usize) -> *i32 { return &self.a[i] }
    fn op [] (self, i: usize) unsafe -> *i32 { return &self.a[i] }
}

class Tok {
    pub var id: i32 = 0
    fn Tok(self) { self.id = 3 }
    @move fn Tok(self, other: Self) { self.id = other.id; other.id = 0 }
}

fn main() -> i32 {
    var s = Split()
    var p: *const i32 = &unsafe s[1]
    var *q = const &unsafe s[2]
    var *e = &unsafe s[3]
    var o = One()
    var *r = const &unsafe o[1]

    var raw: [i32; 3] = [1, 2, 3]
    unsafe raw[1] = 4
    unsafe raw[1] += 1
    var *u = &unsafe raw[2]
    var *c = const &unsafe raw[0]
    var pp: unsafe *i32 = unsafe &raw[0]
    unsafe pp[1] = 5
    unsafe pp[1] += 1
    var w = unsafe *(&unsafe pp[2])

    var v: [Tok]
    v.push(Tok())
    v.push(Tok())
    unsafe v[0] = unsafe v[1]
    return *p + *q + *e + *r + *u + *c + w + *s.peek(0)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
//
// CHECK: unsafe_subscript_place.k:54:19: error [SC182E]: cannot copy a value of type 'Tok'
// CHECK: unsafe_subscript_place.k:54:19: note [I900N]: {{.*}} is an element of a container, and moving an element out into another element is not supported; swap them, or move through a local
