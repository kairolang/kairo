// A generic that holds an object of T and points to one too, called at `void`
// from a duck generic's body, where the call has no instance of its own until
// the outer one is made: a free function, a method through a pointer and a
// duck function, by a written argument and by an inferred one.

struct <T> Span {
    var p: unsafe *T
    var n: usize
}

fn <T> is_null(p: unsafe *T, d: T) -> bool {
    var held: T = d
    return p == &null
}

fn <T> length(const s: Span<T>, d: T) -> usize {
    var held: T = d
    return s.n
}

fn <T: type> duck(p: unsafe *T, d: T, const s: Span<T>) -> usize {
    var held: T = d
    return if (s.p == p) => (s.n) else => 0
}

class Archive {
    pub var seen: i32 = 0
    fn Archive(self) { }
    fn <T> note(self, p: unsafe *T, d: T) {
        var held: T = d
        if p == &null {
            self.seen += 1
        }
    }

    fn <T> both(self, p: unsafe *T, d: T) -> i32 {
        var held: T = d
        return 10
    }

    fn <T> both(self, p: unsafe *T, d: T, n: i32) -> i32 {
        var held: T = d
        return n
    }
}

// two of one name: which one a duck body calls is the instance's question
fn <T> pair(p: unsafe *T, d: T) -> i32 {
    var held: T = d
    return 1
}

fn <T> pair(p: unsafe *T, d: T, n: i32) -> i32 {
    var held: T = d
    return n
}

struct Slots {
    var a: unsafe *void
    var b: Span<void>
}

struct Ints {
    var a: unsafe *i32
    var b: Span<i32>
}

fn <D: type> visit(ar: *Archive, n: *D) -> usize {
    ar->note<void>(n->a, ())
    if !is_null<void>(n->a, ()) {
        return 0
    }

    return length<void>(n->b, ())
}

fn <D: type> visit_ints(ar: *Archive, n: *D) -> usize {
    ar->note<i32>(n->a, 1)
    return if (is_null<i32>(n->a, 1)) => (length<i32>(n->b, 1)) else => 0
}

fn <D: type> pairs(ar: *Archive, n: *D) -> i32 {
    return pair<void>(n->a, ()) + pair<void>(n->a, (), 5) + ar->both<void>(
        n->a,
        (),
    ) + ar->both<void>(n->a, (), 20)
}

fn main() -> i32 {
    var ar = Archive()
    var v  = Slots { a: &null, b: Span<void> { p: &null, n: 4 } }
    if visit(&ar, &v) != 4 || ar.seen != 1 {
        return 1
    }

    var i = Ints { a: &null, b: Span<i32> { p: &null, n: 5 } }
    if visit_ints(&ar, &i) != 5 || ar.seen != 2 {
        return 2
    }

    if duck<void>(v.a, (), v.b) != 4 || duck(v.a, (), v.b) != 4 {
        return 3
    }

    if pairs(&ar, &v) != 36 {
        return 5
    }

    if duck<i32>(i.a, 1, i.b) != 5 || duck(i.a, 1, i.b) != 5 {
        return 4
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
