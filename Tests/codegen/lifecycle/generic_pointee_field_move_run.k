// A field reached through a pointer no binding names (`(q + i)->v`), passed on
// in a generic body: moved at an instance whose type cannot be copied, as
// `q->v` and `*(q + i)` are, and copied at every other.

ffi "c++" import "unordered_map"
ffi "c++" import "vector"

var moves: i32      = 0
var freed: [i32; 8]

class Tok {
    pub var id: i32

    pub fn Tok(self, id: i32) {
        self.id = id
    }

    @move pub fn Tok(self, other: Self) {
        self.id  = other.id
        other.id = 0
        moves += 1
    }

    pub fn op finally(self) {
        freed[self.id as usize] += 1
    }
}

class <K, V> Entry {
    pub var k: K
    pub var v: V

    pub fn Entry(self, k: K, v: V) {
        self.k = k
        self.v = v
    }
}

class <K, V> Slot {
    pub var e: Entry<K, V>

    pub fn Slot(self, k: K, v: V) {
        self.e = Entry<K, V>(k, v)
    }
}

fn <T> pass(x: T) -> T {
    return x
}

fn <K, V> by_value(q: unsafe *Entry<K, V>, i: usize) -> V {
    return unsafe (pass<V>((q + i)->v))
}

fn <K, V> nested(q: unsafe *Slot<K, V>, i: usize) -> V {
    return unsafe (pass<V>((q + i)->e.v))
}

fn <K, V> into_vector(q: unsafe *Entry<K, V>, i: usize) -> cxx::std::vector<V> {
    var out = cxx::std::vector<V>()
    out.reserve(2)
    unsafe {
        out.emplace_back((q + i)->v)
    }

    return out
}

fn <K, V> into_map(q: unsafe *Entry<K, V>, i: usize) -> cxx::std::unordered_map<K, V> {
    var out = cxx::std::unordered_map<K, V>()
    unsafe {
        out.emplace((q + i)->k, (q + i)->v)
    }

    return out
}

fn run() -> i32 {
    var a  = Entry<i32, Tok>(1, Tok(1))
    var b  = Entry<i32, Tok>(2, Tok(2))
    var c  = Entry<i32, Tok>(3, Tok(3))
    var d  = Slot<i32, Tok>(4, Tok(4))
    var va = by_value<i32, Tok>(unsafe (&a as unsafe *Entry<i32, Tok>), 0)
    if va.id != 1 || a.v.id != 0 {
        return 1
    }

    moves = 0
    var vb = into_vector<i32, Tok>(unsafe (&b as unsafe *Entry<i32, Tok>), 0)
    if moves != 1 || vb[0].id != 2 || b.v.id != 0 {
        return 2
    }

    moves = 0
    var vc = into_map<i32, Tok>(unsafe (&c as unsafe *Entry<i32, Tok>), 0)
    if moves != 1 || vc.size() != 1 || vc.at(3).id != 3 || c.v.id != 0 || c.k != 3 {
        return 3
    }

    var vd = nested<i32, Tok>(unsafe (&d as unsafe *Slot<i32, Tok>), 0)
    if vd.id != 4 || d.e.v.id != 0 {
        return 4
    }

    return 0
}

fn main() -> i32 {
    var r = run()
    if r != 0 {
        return r
    }

    for var i: usize = 1; i < 5; ++i {
        if freed[i] != 1 {
            return 10 + i as i32
        }
    }

    var        e  = Entry<i32, i64>(5, 6)
    var unsafe *p = unsafe (&e as unsafe *Entry<i32, i64>)
    if by_value<i32, i64>(p, 0) != 6 || into_vector<i32, i64>(p, 0)[0] != 6 || e.v != 6 {
        return 5
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
