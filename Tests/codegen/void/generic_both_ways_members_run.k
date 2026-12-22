// Members of a record that holds an object of T and points to one too, at
// `void` and at a sized type: methods, method templates, statics, an override
// through a base, an extension's members, a partial specialization, and steps
// and reads through `*T`, whose stride at `void` is 0.

class <T> Cell {
    pub static made: i32 = 0
    pub var    v:    T
    pub var    p:    *T

    fn Cell(self, v: T, p: *T) {
        self.v = v
        self.p = p
        Cell<T>::made += 1
    }

    virtual fn get(const self) -> *T {
        return self.p
    }

    fn set(self, q: *T) {
        self.p = q
    }

    fn maybe(const self) -> *T? {
        return self.p
    }

    fn read(const self) -> T {
        return *self.p
    }

    fn <U> with(const self, q: *T, u: U) -> U? {
        if q == self.p {
            return u
        }

        return null
    }
}

class <T> Twice derives Cell<T> {
    pub var q: *T

    fn Twice(self, v: T, p: *T, q: *T) {
        Cell<T>::Cell(self, v, p)
        self.q = q
    }

    override fn get(const self) -> *T {
        return self.q
    }
}

class Notes {
    pub var n: i32 = 0
    fn Notes(self) { }
    fn <T> add(self, p: *T, d: T) -> *T {
        var held: T = d
        self.n += 1
        return p
    }

    static fn <T> id(p: *T, d: T) -> *T {
        var held: T = d
        return p
    }
}

struct <T> Span {
    var p: *T
    var n: usize
}

extend <T> Span<T> {
    fn len(const self) -> usize {
        return self.n
    }

    fn start(const self, d: T) -> *T {
        var held: T = d
        return self.p
    }
}

struct <T> View {
    var p: *T
    var n: usize
}

struct <T> View<const T> {
    var c: *const T
    var d: T
}

fn <T> walk(p: unsafe *T, d: T) -> usize {
    unsafe {
        var q = p + 3
        q += 2
        q -= 1
        ++q
        q++
        --q
        q--
        var a: T = *q
        var b: T = q[2]
        *q   = a
        q[1] = b
        q[0] = d
        var r = q + 1
        return (r as usize) - (p as usize)
    }
}

fn <T> through(b: *Cell<T>) -> *T {
    return b->get()
}

fn at_void() -> i32 {
    var u: void
    var w: void
    var p: *void = &u
    var q: *void = &w
    var c        = Cell<void>((), p)
    if c.get() != p || c.maybe() == &null {
        return 1
    }

    c.set(q)
    c.read()
    if c.get() != q || Cell<void>::made != 1 {
        return 2
    }

    var x = c.with<i32>(q, 5)
    var y = c.with(p, 5)
    if x == null || y != null {
        return 3
    }

    var pp: **void = &c.p
    if *pp != q {
        return 4
    }

    var t              = Twice<void>(u, p, q)
    var b: *Cell<void> = &t
    if t.get() != q || through<void>(b) != q || through(b) != q || t.p != p {
        return 5
    }

    var n = Notes()
    if n.add<void>(p, u) != p || n.add(q, u) != q || n.n != 2 {
        return 6
    }

    if Notes::id<void>(p, u) != p || Notes::id(q, u) != q {
        return 7
    }

    var s = Span<void> { p: p, n: 4 }
    if s.len() != 4 || s.start(u) != p {
        return 8
    }

    var v = View<const void> { c: p, d: u }
    var z = View<void> { p: q, n: 1 }
    if v.c != p || z.p != q {
        return 9
    }

    var unsafe *r = unsafe (p as unsafe *void)
    if walk<void>(r, u) != 0 || walk(r, u) != 0 {
        return 10
    }

    return 0
}

fn at_i32() -> i32 {
    var i: i32 = 7
    var j: i32 = 8
    var c      = Cell<i32>(1, &i)
    c.set(&j)
    if c.read() != 8 || c.v != 1 || Cell<i32>::made != 1 {
        return 1
    }

    if c.with(&j, 2) == null || c.with(&i, 2) != null {
        return 2
    }

    var t             = Twice<i32>(1, &i, &j)
    var b: *Cell<i32> = &t
    if *through(b) != 8 || *t.p != 7 {
        return 3
    }

    var n = Notes()
    if *n.add(&i, 0) != 7 || *Notes::id<i32>(&j, 0) != 8 {
        return 4
    }

    var s = Span<i32> { p: &i, n: 4 }
    if s.len() != 4 || *s.start(0) != 7 {
        return 5
    }

    var        ints: [i32; 8] = [0, 1, 2, 3, 4, 5, 6, 7]
    var unsafe *r             = unsafe (&ints[0] as unsafe *i32)
    if walk(r, 9) != 20 || ints[4] != 9 || ints[5] != 6 {
        return 6
    }

    return 0
}

fn main() -> i32 {
    var a = at_void()
    if a != 0 {
        return a
    }

    var b = at_i32()
    return if (b != 0) => 40 + b else => 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
