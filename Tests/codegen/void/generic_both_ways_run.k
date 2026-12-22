// A generic that holds an object of T and points to one too, at `void`: every
// type built from `*T` is the type the caller built from `*void`, so a value
// crosses as an argument, a result, a field, a nullable, a list element, a
// place and a fn value. Each form is written with its argument and inferred
// from a call, and runs at a sized type beside it.

struct <T> Span {
    var p: *T
    var n: usize
}

struct <T> Both {
    var v: T
    var p: *T
}

fn <T> at(const s: Span<T>, d: T) -> T {
    return if (s.n == 0) => d else => *s.p
}

fn <T> count(const s: Span<T>, d: T) -> usize {
    var held: T = d
    return s.n
}

fn <T> whole(p: *T, d: T) -> Span<T> {
    var held: T = d
    return Span<T> { p: p, n: 6 }
}

fn <T> has(p: *T?, d: T) -> bool {
    var held: T = d
    return p != &null
}

fn <T> maybe(p: *T, d: T, on: bool) -> *T? {
    var held: T = d
    if on {
        return p
    }

    return &null
}

fn <T> first(const v: [*T], d: T) -> *T {
    var held: T = d
    return v[0]
}

fn <T> spans(const v: [Span<T>], d: T) -> usize {
    var held:  T     = d
    var total: usize = 0
    for s in v {
        total += s.n
    }

    return total
}

fn <T> aim(@inout p: *T, q: *T, d: T) {
    var held: T = d
    p = q
}

fn <T> same(p: *T, q: *T, d: T) -> bool {
    var held: T = d
    return p == q
}

fn <T> apply(f: fn(*T, *T) -> bool, p: *T, d: T) -> bool {
    var held: T = d
    return f(p, p)
}

fn <T> tester(d: T) -> fn(*T, *T) -> bool {
    var held: T = d
    return fn (p: *T, q: *T) -> bool { return p == q }
}

fn <T> none(d: T) -> *T? {
    var held: T = d
    return &null
}

// calls the others with its own T
fn <T> outer(p: *T, d: T) -> usize {
    var list: [*T] = [p]
    var s          = whole(p, d)
    if first(list, d) != p || !same<T>(first<T>(list, d), p, d) {
        return 0
    }

    return count(s, d) + count<T>(s, d)
}

// two parameters, either of them `void`
fn <K, V> pick(k: *K, v: *V, kd: K, vd: V) -> *V {
    var hk: K   = kd
    var hv: V   = vd
    var kk: *K? = k
    var vv: *V? = v
    return if (kk == &null || vv == &null) => v else => v
}

fn void_same(p: *void, q: *void) -> bool {
    return p == q
}

fn at_void() -> i32 {
    var u: void
    var w: void
    var p: *void = &u
    var q: *void = &w
    var s        = Span<void> { p: p, n: 3 }
    at<void>(s, u)
    at(s, u)
    if count<void>(s, u) != 3 || count(s, u) != 3 {
        return 1
    }

    var a: Span<void> = whole<void>(p, u)
    var b: Span<void> = whole(p, u)
    if a.p != p || a.n != 6 || b.p != p {
        return 2
    }

    var np: *void? = p
    var nn: *void? = &null
    if !has<void>(np, u) || !has(np, u) || has<void>(nn, u) || has(nn, u) {
        return 3
    }

    var m1: *void? = maybe<void>(p, u, true)
    var m2: *void? = maybe(p, u, false)
    if m1 == &null || m2 != &null {
        return 4
    }

    var c = Both<void> { v: (), p: p }
    c.p = q
    var r: *void = c.p
    if r != q || c.p == p {
        return 5
    }

    var list: [*void] = []
    list.push(q)
    list.push(p)
    if first<void>(list, u) != q || first(list, u) != q {
        return 6
    }

    var many: [Span<void>] = []
    many.push(s)
    many.push(a)
    if spans<void>(many, u) != 9 || spans(many, u) != 9 {
        return 7
    }

    var t: *void = p
    aim<void>(&t, q, u)
    if t != q {
        return 8
    }

    aim(&t, p, u)
    if t != p {
        return 9
    }

    var f: fn(*void, *void, void) -> bool = same<void>
    if !f(p, p, u) || f(p, q, u) {
        return 10
    }

    if !apply<void>(void_same, p, u) || !apply(void_same, p, u) {
        return 11
    }

    var g: fn(*void, *void) -> bool = tester<void>(u)
    var h                           = tester(u)
    if !g(p, p) || g(p, q) || !h(q, q) {
        return 12
    }

    var z: *void? = none<void>(u)
    if z != &null || none(u) != &null {
        return 13
    }

    if outer<void>(p, u) != 12 || outer(p, u) != 12 {
        return 14
    }

    var i: i32 = 5
    if pick<void, i32>(p, &i, u, 1) != &i || pick(p, &i, u, 1) != &i {
        return 15
    }

    if pick<i32, void>(&i, p, 1, u) != p || pick(&i, p, 1, u) != p {
        return 16
    }

    if pick<void, void>(p, q, u, u) != q || pick(p, q, u, u) != q {
        return 17
    }

    return 0
}

fn at_i32() -> i32 {
    var i: i32 = 7
    var j: i32 = 8
    var s      = Span<i32> { p: &i, n: 3 }
    if at<i32>(s, 0) != 7 || at(s, 0) != 7 || count(s, 0) != 3 {
        return 1
    }

    var a = whole<i32>(&i, 0)
    if *a.p != 7 || a.n != 6 {
        return 2
    }

    var np: *i32? = &i
    if !has<i32>(np, 0) || !has(np, 0) {
        return 3
    }

    var c = Both<i32> { v: 1, p: &i }
    c.p = &j
    if *c.p != 8 || c.v != 1 {
        return 4
    }

    var list: [*i32] = []
    list.push(&j)
    if *first<i32>(list, 0) != 8 || *first(list, 0) != 8 {
        return 5
    }

    var t: *i32 = &i
    aim<i32>(&t, &j, 0)
    if *t != 8 {
        return 6
    }

    var f: fn(*i32, *i32, i32) -> bool = same<i32>
    if !f(&i, &i, 0) || f(&i, &j, 0) {
        return 7
    }

    var h = tester(1)
    if !h(&i, &i) || h(&i, &j) {
        return 8
    }

    if outer<i32>(&i, 0) != 12 || outer(&i, 0) != 12 {
        return 9
    }

    if *pick(&i, &j, 0, 0) != 8 {
        return 10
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
