// A `T?` is Copyable where `T` is a COPY type: over a move-only value it meets
// no `Copyable` bound, on its own, in a struct or as a vector's element.

class Tr {
    pub var id: i32
    pub fn Tr(self, id: i32) {
        self.id = id
    }

    @move pub fn Tr(self, other: Self) {
        self.id = other.id
    }
}

struct Held { var a: Tr? }

fn <T impl Copyable> dup(const x: T) -> T {
    return x.copy()
}

fn refused(const a: Tr?, const b: Held, const c: [Tr?], const d: string?) {
    var w? = dup(a)
    var x  = dup(b)
    var y  = c.copy()
    var z? = dup(d)
}

fn taken(const a: i32?, const b: [i32?], const c: (*Tr)?) {
    var w? = dup(a)
    var x  = b.copy()
    var y? = dup(c)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=": error"
// CHECK: nullable_not_copyable.k:22:{{[0-9]+}}: error [SC162E]: 'Tr?' does not conform to 'Copyable'
// CHECK: nullable_not_copyable.k:23:{{[0-9]+}}: error [SC162E]: 'Held' does not conform to 'Copyable'
// CHECK: nullable_not_copyable.k:24:{{[0-9]+}}: error [SC162E]: 'Tr?' does not conform to 'Copyable'
// CHECK: nullable_not_copyable.k:25:{{[0-9]+}}: error [SC162E]: 'string?' does not conform to 'Copyable'
