// Partial specializations selected by a conformance, compiled and run: a
// bound on the partial's own parameter and the `requires P impl I` form. An
// argument that conforms gets the partial's body, one that does not gets
// the primary's, and the backend takes the same body (the home's
// static_assert on __kairo_spec). `Appendable` requires only a generic
// associated type: its test is the member template itself, so `i64`, which
// has none, still falls through.
interface Named {
    fn name(const self) -> i32
}

interface Appendable {
    type <T> append
}

class Seq {
    pub fn Seq(self) { }
    pub fn name(const self) -> i32 { return 7 }
}

struct <...Values> List {
    type <Value> append = List<Values..., Value>
}

class <A, S> Holder {
    pub var prim: i32 = 1

    pub fn Holder(self) { }
    pub fn get(const self) -> i32 { return self.prim }
}

class <A, S impl Named> Holder<A, S> {
    pub var mine: i32 = 2

    pub fn Holder(self) { }
    pub fn get(const self) -> i32 { return self.mine * 10 }
    pub fn ask(const self, s: *S) -> i32 { return s->name() }
}

struct <T> Conf {
    eval which: i32 = 0
}

struct <P> Conf<*P> requires P impl Named {
    eval which: i32 = 1
}

struct <A, S> Grow {
    eval which: i32 = 0
}

struct <A, S impl Appendable> Grow<A, S> {
    eval which: i32 = 1
}

fn main() -> i32 {
    var s = Seq()
    var h = Holder<i32, Seq>()
    var p = Holder<i32, i64>()
    if h.get() != 20 || p.get() != 1 || h.ask(&s) != 7 {
        return 1
    }

    if Conf<*Seq>::which != 1 || Conf<*i64>::which != 0 || Conf<Seq>::which != 0 {
        return 2
    }

    if Grow<i32, List<i8>>::which != 1 || Grow<i32, i64>::which != 0 {
        return 3
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 0
