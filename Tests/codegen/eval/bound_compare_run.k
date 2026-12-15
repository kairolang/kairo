// A comparison through an interface bound evaluates in an eval fn wherever the
// type argument's own operator does: a primitive's, an `eval fn op ==` of a
// record or of an extension, generic ones included, and a tuple of primitives.

eval fn <T impl Eq> same(const a: T, const b: T) -> bool {
    return a == b
}

eval fn <T impl Eq> differ(a: T, b: T) -> bool {
    return a != b && !same(a, b)
}

eval fn <T impl Ord> most(a: T, b: T) -> T {
    return if (a < b) => (b) else => a
}

// its own member
struct Own {
    var x: i32 = 0

    eval fn op == (const self, const o: Own) -> bool = self.x == o.x
}

// an extension's, declared
struct Ext {
    var x: i32 = 0
}

extend Ext impl Eq {
    pub eval fn op == (const self, const o: Ext) -> bool = self.x == o.x
}

// a generic extension's, declared: through its element's bound again
struct <T> Wrap {
    var x: T
}

extend <T impl Eq> Wrap<T> impl Eq {
    pub eval fn op == (const self, const o: Wrap<T>) -> bool = self.x == o.x
}

// a generic record's own, met with no `impl`
struct <T> Pair {
    var a: i32 = 0
    var b: T

    eval fn op == (const self, const o: Pair<T>) -> bool = self.a == o.a
}

eval INTS = same(3, 3) && differ('a', 'b') && !same(2.5, 3.5)
eval OWN = same(Own { x: 1 }, Own { x: 1 }) && differ(Own { x: 1 }, Own { x: 2 })
eval EXT = same(Ext { x: 1 }, Ext { x: 1 }) && differ(Ext { x: 1 }, Ext { x: 2 })
eval WRAP = differ(Wrap<i32> { x: 1 }, Wrap<i32> { x: 2 })
    && same(Wrap<Ext> { x: Ext { x: 4 } }, Wrap<Ext> { x: Ext { x: 4 } })
eval PAIR  = same(Pair<i32> { a: 1, b: 2 }, Pair<i32> { a: 1, b: 3 })
eval TUPLE = same((1, 'a'), (1, 'a')) && differ((1, 2), (1, 3))
eval MOST  = most(3, 9) + most(5, 4)

// the same eval fn's operator at run time, on primitives
fn <T impl Eq> count(const v: [T], const x: T) -> i32 {
    var n = 0
    for var i: usize = 0; i < v.size(); ++i {
        if v[i] == x {
            n += 1
        }
    }

    return n
}

fn main() -> i32 {
    eval assert INTS && OWN && EXT && WRAP && PAIR && TUPLE
    eval assert MOST == 14
    return if (INTS && OWN && EXT && WRAP && PAIR && TUPLE && count([1, 2, 1], 1) == 2) => (0)
           else => 1
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
