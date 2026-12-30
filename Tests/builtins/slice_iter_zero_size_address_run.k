// The pointers a slice iterator gives over zero-sized elements: each is the
// slice's address, so it is aligned and equal to every other, from either end
// and after the walk is cut.

import std::iter::*

struct E { }

struct A8 { var z: [u64; 0] }

fn <T> at(p: *const T) -> usize {
    return unsafe (p as unsafe *const u8 as usize)
}

/// The steps of `it` that gave an address other than `base`, taking from the
/// front or the back by the bits of `order`, plus 100 per missing element.
fn <T> walk(it: SliceIter<T>, base: usize, n: usize, order: usize) -> usize {
    var bad:  usize = 0
    var seen: usize = 0
    var i:    usize = 0
    loop {
        var *p? = if ((order >> i) & 1) == 0 => it.next() else => it.next_back()
        i += 1
        if !p? {
            break
        }

        seen += 1
        if at(unwrap!(p)) != base {
            bad += 1
        }
    }

    return bad + 100 * (if seen == n => 0 else => 1)
}

fn <T> walk_mut(it: SliceIterMut<T>, base: usize, n: usize, order: usize) -> usize {
    var bad:  usize = 0
    var seen: usize = 0
    var i:    usize = 0
    loop {
        var *p? = if ((order >> i) & 1) == 0 => it.next() else => it.next_back()
        i += 1
        if !p? {
            break
        }

        seen += 1
        if at(unwrap!(p)) != base {
            bad += 1
        }
    }

    return bad + 100 * (if seen == n => 0 else => 1)
}

/// next only, next_back only, and both mixed, for both iterators.
fn <T> slices(s: [T;], n: usize) -> bool {
    var base = at(const &s[0])
    var ok   = true
    for order in [0usize, 15usize, 5usize, 10usize, 6usize] {
        ok = ok && walk(s.iter(), base, n, order) == 0
        ok = ok && walk_mut(s.iter_mut(), base, n, order) == 0
    }

    return ok
}

/// keep_last, keep_first and as_slice after two steps.
fn <T> cut(s: [T;]) -> bool {
    var base = at(const &s[0])

    var a = s.iter()
    a.next()
    a.next_back()
    if a.remaining() != 2 || a.as_slice().size() != 2 || at(const &a.as_slice()[0]) != base {
        return false
    }

    a.keep_last(1)
    if a.remaining() != 1 || walk(a, base, 1, 0) != 0 {
        return false
    }

    var b = s.iter()
    b.next()
    b.next()
    b.keep_first(1)
    if walk(b, base, 1, 0) != 0 {
        return false
    }

    var m = s.iter_mut()
    m.next()
    m.next()
    m.keep_last(1)
    if m.remaining() != 1 || walk_mut(m, base, 1, 0) != 0 {
        return false
    }

    var k = s.iter_mut()
    k.next_back()
    k.keep_first(2)
    return walk_mut(k, base, 2, 0) == 0
}

fn main() -> i32 {
    var a: [E; 4]
    var s: [E;]   = a[0..4]
    if !slices(s, 4) {
        return 1
    }

    if !cut(s) {
        return 2
    }

    var w:  [A8; 4]
    var ws: [A8;]   = w[0..4]
    if !slices(ws, 4) || !cut(ws) || at(const &ws[0]) % 8 != 0 {
        return 3
    }

    var v: [E] = []
    for i in 0..4 {
        v.push(E { })
    }

    var base = at(const &v[0])
    if walk(v.iter(), base, 4, 6) != 0 || walk_mut(v.iter_mut(), base, 4, 9) != 0 {
        return 4
    }

    var r   = iter(s.iter()).rev()
    var *x? = r.next()
    var *y? = r.next()
    if !x? || !y? || at(unwrap!(x)) != base_of(s) || at(unwrap!(y)) != base_of(s) || r.count() != 2 {
        return 5
    }

    var sk  = iter(s.iter()).skip(2)
    var *z? = sk.next()
    if !z? || at(unwrap!(z)) != base_of(s) || sk.count() != 1 {
        return 6
    }

    var t   = iter(s.iter()).take(2)
    var *u? = t.next()
    if !u? || at(unwrap!(u)) != base_of(s) || t.count() != 1 {
        return 7
    }

    var chunked: usize = 0
    for c in s.chunks(3) {
        var it = c.iter()
        it.next()
        var *p? = it.next()
        if p? && at(unwrap!(p)) != base_of(s) {
            return 8
        }

        chunked += c.size()
    }

    if chunked != 4 {
        return 9
    }

    var   n:  [i32; 4]     = [1, 2, 3, 4]
    const ns: [const i32;] = n[0..4]
    var   ni               = ns.iter()
    var   *f?              = ni.next()
    var   *g?              = ni.next_back()
    ni.keep_last(1)
    var *h? = ni.next()
    if !f? || !g? || !h? || *unwrap!(f) != 1 || *unwrap!(g) != 4 || *unwrap!(h) != 3 || ni.remaining() != 0 {
        return 10
    }

    return 0
}

fn base_of(s: [E;]) -> usize {
    return at(const &s[0])
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
