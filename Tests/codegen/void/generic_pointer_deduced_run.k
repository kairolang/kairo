// A generic whose parameter is a pointer to its own type parameter, called
// with nothing to name its arguments: from a generic body, a duck body, and
// as a static member of a generic record whose own parameter its pointer
// names. Each call reaches the function with its arguments deduced from the
// pointer, `void` included.

fn <T> is_null(p: unsafe *T) -> bool {
    return p == &null
}

fn <T> fwd(p: unsafe *T) -> bool {
    return is_null(p)
}

fn <T> fwd_named(p: unsafe *T) -> bool {
    return is_null<T>(p)
}

fn <T: type> duck(p: unsafe *T) -> bool {
    return is_null(p)
}

interface <T> Sink {
    fn take(self, x: T) -> bool
}

class Pos impl Sink<i32> {
    fn Pos(self) { }
    fn take(self, x: i32) -> bool {
        return x > 0
    }
}

class <I> Drive {
    static fn <S impl Sink<I>> run(it: *I, s: *S) -> bool {
        return s->take(*it)
    }

    static fn <S> both(it: *I, s: *S) -> bool {
        return it != &null && s != &null
    }
}

fn main() -> i32 {
    var x: unsafe *void = &null
    var y: unsafe *i32  = &null
    if !fwd(x) || !fwd_named(x) || !fwd(y) || !fwd<void>(x) {
        return 1
    }

    if !duck(x) || !duck(y) {
        return 2
    }

    var a: i32  = 3
    var k       = Pos()
    var u: void
    if !Drive<i32>::run(&a, &k) || !Drive<i32>::both(&a, &u) {
        return 3
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
