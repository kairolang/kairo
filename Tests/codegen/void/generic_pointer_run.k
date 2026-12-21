// A pointer to a type parameter at `void` is the pointer a written `*void`
// is: one type, so a value crosses between the two in every position. Each
// form is written with its argument and inferred from a call.

fn <T> is_null(p: unsafe *T) -> bool {
    return p == &null
}

fn <T> same(p: *T, q: *T) -> bool {
    return p == q
}

fn <T> nul() -> unsafe *T {
    return &null
}

fn <T> pass(p: *T) -> *T {
    return p
}

fn <T> has(p: *T?) -> bool {
    return p != &null
}

fn <T> first(const v: [unsafe *T]) -> unsafe *T {
    return v[0]
}

fn raw(p: unsafe *void) -> bool {
    return p == &null
}

struct <T> Slot {
    var p: unsafe *T
    var r: *T
}

fn <T> slot(p: unsafe *T, r: *T) -> Slot<T> {
    return Slot<T> { p: p, r: r }
}

class <T> Holder {
    pub var p: unsafe *T = &null
    fn Holder(self) { }
    fn set(self, q: unsafe *T) {
        self.p = q
    }

    fn get(self) -> unsafe *T {
        return self.p
    }
}

class Archive {
    pub var seen: i32 = 0
    fn Archive(self) { }
    fn <T> note_null(self, p: unsafe *T) {
        if p == &null {
            self.seen += 1
        }
    }
}

// Steps and reads through a `*T`: stride 0 and the unit at `void`, the
// element's stride at a sized T. The bytes moved, for both.
fn <T> walk(p: unsafe *T) -> usize {
    unsafe {
        var q = p + 3
        q += 2
        q -= 1
        ++q
        q++
        --q
        q--
        var v: T = *q
        var w: T = q[2]
        *q   = v
        q[1] = w
        return (q as usize) - (p as usize)
    }
}

fn main() -> i32 {
    var x: unsafe *void = &null
    if !is_null<void>(x) || !is_null(x) {
        return 1
    }

    var u: void
    var p: *void = &u
    if !same<void>(p, p) || !same(p, p) {
        return 2
    }

    var n1: unsafe *void = nul<void>()
    if !raw(nul<void>()) || n1 != &null {
        return 3
    }

    var p1: *void = pass<void>(p)
    var p2: *void = pass(p)
    if p1 != p || p2 != p {
        return 4
    }

    var np: *void? = p
    var nn: *void? = &null
    if !has<void>(np) || !has(np) || has(nn) {
        return 5
    }

    var v: [unsafe *void] = []
    v.push(x)
    if first<void>(v) != &null || !is_null(first(v)) {
        return 6
    }

    var s = Slot<void> { p: x, r: p }
    s.p = x
    s.r = p
    var sp: unsafe *void = s.p
    var sr: *void        = s.r
    var t                = slot(x, p)
    if sp != &null || sr != p || !is_null(t.p) || t.r != p {
        return 7
    }

    var h = Holder<void>()
    h.set(x)
    var hx: unsafe *void = h.get()
    if hx != &null {
        return 8
    }

    var g: fn(unsafe *void) -> bool = is_null<void>
    if !g(x) {
        return 9
    }

    var ar  = Archive()
    var *pa = &ar
    pa->note_null<void>(x)
    pa->note_null(x)
    if ar.seen != 2 {
        return 10
    }

    var unsafe *pu = unsafe (p as unsafe *void)
    if walk<void>(pu) != 0 || walk(pu) != 0 {
        return 11
    }

    var        ints: [i32; 8] = [0, 1, 2, 3, 4, 5, 6, 7]
    var unsafe *pi            = unsafe (&ints[0] as unsafe *i32)
    if walk(pi) != 16 || walk<i32>(pi) != 16 || ints[5] != 6 {
        return 12
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
