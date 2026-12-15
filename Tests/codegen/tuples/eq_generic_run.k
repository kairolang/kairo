// `==` on a tuple whose elements a generic body's parameters type compares
// element by element at each instance: in a function, a record's member, an
// extension's member reached only through an interface bound, an eval fn, and
// nested.

struct P {
    var x: i32 = 0

    fn op == (const self, const o: P) -> bool {
        return self.x == o.x
    }
}

fn <E impl Eq> pair(a: (E, i32), b: (E, i32)) -> bool {
    return a == b
}

fn <E impl Hash> nested(const a: (i32, (E, bool)), const b: (i32, (E, bool))) -> bool {
    return !(a != b)
}

eval fn <E impl Eq> early(const a: (E, E), const b: (E, E)) -> bool {
    return a == b
}

class <E impl Eq> Cell {
    pub var kv: (E, i32)

    fn Cell(self, e: E) {
        self.kv = (e, 1)
    }

    fn holds(const self, const o: (E, i32)) -> bool {
        return self.kv == o
    }
}

struct <E> Entry {
    var kv: (E, i32)
}

extend <E impl Eq> Entry<E> impl Eq {
    pub fn op == (const self, const o: Entry<E>) -> bool {
        return self.kv == o.kv
    }
}

fn <T impl Eq> same(const a: T, const b: T) -> bool {
    return a == b
}

fn main() -> i32 {
    eval assert early((1, 2), (1, 2)) && !early(('a', 'b'), ('a', 'c'))
    if !pair((1, 2), (1, 2)) || pair((1, 2), (3, 2)) {
        return 1
    }

    if !pair((P { x: 1 }, 2), (P { x: 1 }, 2)) || pair((P { x: 1 }, 2), (P { x: 2 }, 2)) {
        return 2
    }

    if !nested((1, (2, true)), (1, (2, true))) || nested((1, (2, true)), (1, (2, false))) {
        return 3
    }

    var c = Cell<u8>(7u8)
    if !c.holds((7u8, 1)) || c.holds((8u8, 1)) {
        return 4
    }

    if !same(Entry<i64> { kv: (1i64, 2) }, Entry<i64> { kv: (1i64, 2) }) {
        return 5
    }

    return if (same(Entry<i64> { kv: (1i64, 2) }, Entry<i64> { kv: (1i64, 3) })) => (6) else => 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
