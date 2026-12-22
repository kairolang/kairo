// A `bool?` is one byte: the `bool`'s byte holds 0 or 1 while present and 2
// for null, and each further `?` or dataless variant takes the next value. A
// `bool` is read only where one was stored, so every position a `bool?` takes
// behaves as it does at two bytes. The exit status is the number of the first
// failing case.

ffi "c++" import "atomic"
ffi "c++" import "utility"

import std::io

struct Flags { var a: bool?; var b: bool?; var n: u8 }
class Holder {
    pub var f: bool? = null
    pub fn Holder(self) { }
}

type Twice = (bool?)?

var g_null:  bool? = null
var g_false: bool? = false
var g_true:  bool? = true

enum Msg { Flag { v: bool? }, Count { n: i32 }, Quit }
enum Tri { Known { v: bool }, Unknown, Never }
enum <T> Opt { Some { v: T }, None }

eval fn pick(n: i32) -> bool? {
    if n == 0 {
        return null
    }

    return n == 1
}

eval E_NULL:  bool? = pick(0)
eval E_TRUE:  bool? = pick(1)
eval E_FALSE: bool? = pick(2)

fn id(v: bool?) -> bool? = v

fn code(v: bool?) -> i32 {
    if v == null {
        return 2
    }

    if unwrap!(v) {
        return 1
    }

    return 0
}

fn matched(v: bool?) -> i32 = match v {
    case null  => 2
    case true  => 1
    case false => 0
}

fn bound(v: bool?) -> i32 {
    if v != null {
        var b = v
        return if (b) => (1) else => 0
    }

    return 2
}

fn nested(v: (bool?)?) -> i32 {
    if v == null {
        return 3
    }

    return code(unwrap!(v))
}

fn <T> pass(v: T?) -> T? = v
fn <T> is_none(v: T?) -> bool = v == null

fn opt_code(o: Opt<bool>) -> i32 = match o {
    case .Some(var v) => if (v) => (1) else => 0
    case .None        => 2
}

fn tri_code(t: Tri) -> i32 = match t {
    case .Known(var v) => if (v) => (1) else => 0
    case .Unknown      => 2
    case .Never        => 3
}

fn msg_code(m: Msg) -> i32 = match m {
    case .Flag(var v)  => code(v)
    case .Count(var n) => n + 10
    case .Quit         => 9
}

fn flip(@inout v: bool) {
    v = !v
}

fn clear(@inout v: bool?) {
    v = null
}

fn set_through(p: *(bool?), x: bool?) {
    *p = x
}

fn sizes() -> i32 {
    if sizeof bool? != 1 {
        return 1
    }

    if sizeof Twice != 1 {
        return 2
    }

    if sizeof [bool?; 4] != 4 {
        return 3
    }

    if sizeof Flags != 3 {
        return 4
    }

    if sizeof Tri != 1 {
        return 5
    }

    if sizeof Opt<bool> != 1 {
        return 6
    }

    if sizeof Opt<bool?> != 1 {
        return 7
    }

    if sizeof *(bool?) != sizeof usize {
        return 8
    }

    if __builtin_niche_of<(bool?)>() != 253 {
        return 9
    }

    if __builtin_niche_of<(bool?)?>() != 252 {
        return 10
    }

    return 0
}

fn locals() -> i32 {
    var n: bool? = null
    var f: bool? = false
    var t: bool? = true
    if code(n) != 2 || code(f) != 0 || code(t) != 1 {
        return 21
    }

    if code(id(n)) != 2 || code(id(f)) != 0 || code(id(t)) != 1 {
        return 22
    }

    if matched(n) != 2 || matched(f) != 0 || matched(t) != 1 {
        return 23
    }

    if bound(n) != 2 || bound(f) != 0 || bound(t) != 1 {
        return 24
    }

    if !(n == null) || f == null || t == null {
        return 25
    }

    if n == f || n == t || f == t || !(n == n) || !(f == f) || !(t == t) {
        return 26
    }

    if n == true || n == false || !(f == false) || !(t == true) {
        return 27
    }

    if (n ?? true) != true || (n ?? false) != false || (f ?? true) != false {
        return 28
    }

    // copy, assignment, swap
    var a   = t
    var b   = n
    var tmp = a
    a = b
    b = tmp
    if code(a) != 2 || code(b) != 1 {
        return 29
    }

    a = false
    if code(a) != 0 {
        return 30
    }

    a = null
    if code(a) != 2 {
        return 31
    }

    a = f
    b = f
    clear(&a)
    if code(a) != 2 || code(b) != 0 {
        return 32
    }

    // a pointer to the nullable, and a reference to the bool inside it
    var p: *(bool?) = &a
    set_through(p, true)
    if code(a) != 1 || code(*p) != 1 {
        return 33
    }

    set_through(p, null)
    if code(a) != 2 {
        return 34
    }

    var w: bool? = true
    if w != null {
        flip(&unwrap!(w))
    }

    if code(w) != 0 {
        return 35
    }

    var r: *bool = &unwrap!(w)
    *r = true
    if code(w) != 1 {
        return 36
    }

    return 0
}

fn aggregates() -> i32 {
    var s = Flags { a: null, b: true, n: 7 }
    if code(s.a) != 2 || code(s.b) != 1 || s.n != 7 {
        return 41
    }

    s.a = false
    s.b = null
    if code(s.a) != 0 || code(s.b) != 2 || s.n != 7 {
        return 42
    }

    var h = Holder()
    if code(h.f) != 2 {
        return 43
    }

    h.f = true
    if code(h.f) != 1 {
        return 44
    }

    var arr: [bool?; 3] = [null, false, true]
    if code(arr[0]) != 2 || code(arr[1]) != 0 || code(arr[2]) != 1 {
        return 45
    }

    arr[0] = arr[2]
    arr[2] = null
    if code(arr[0]) != 1 || code(arr[2]) != 2 || code(arr[1]) != 0 {
        return 46
    }

    var v: [bool?]
    v.push(null)
    v.push(true)
    v.push(false)
    if code(v[0]) != 2 || code(v[1]) != 1 || code(v[2]) != 0 {
        return 47
    }

    if code(g_null) != 2 || code(g_false) != 0 || code(g_true) != 1 {
        return 48
    }

    g_null = true
    g_true = null
    if code(g_null) != 1 || code(g_true) != 2 {
        return 49
    }

    var tup = (g_true, g_false, 5)
    if code(tup.0) != 2 || code(tup.1) != 0 || tup.2 != 5 {
        return 50
    }

    return 0
}

fn enums_and_generics() -> i32 {
    var nn: (bool?)? = null
    var inner: bool? = null
    var ns: (bool?)? = inner
    var nf: bool? = false
    var nsf: (bool?)? = nf
    if nested(nn) != 3 || nested(ns) != 2 || nested(nsf) != 0 {
        return 61
    }

    if nn == ns || !(nn == nn) || !(ns == ns) || ns == nsf {
        return 62
    }

    var nc = nn
    nc = nsf
    if nested(nc) != 0 {
        return 63
    }

    if msg_code(Msg::Flag { v: null }) != 2 || msg_code(Msg::Flag { v: true }) != 1 {
        return 64
    }

    if msg_code(Msg::Count { n: 1 }) != 11 || msg_code(Msg::Quit) != 9 {
        return 65
    }

    if tri_code(Tri::Known { v: false }) != 0 || tri_code(Tri::Known { v: true }) != 1 {
        return 66
    }

    if tri_code(Tri::Unknown) != 2 || tri_code(Tri::Never) != 3 {
        return 67
    }

    var u:  Tri = Tri::Unknown
    var nv: Tri = Tri::Never
    var k:  Tri = Tri::Known { v: true }
    if u == nv || u == k || !(u == u) || !(k == k) {
        return 68
    }

    var ot: Tri? = null
    var os: Tri? = u
    if ot != null || os == null {
        return 69
    }

    var on:  Opt<bool> = Opt<bool>::None
    var of_: Opt<bool> = Opt<bool>::Some { v: false }
    if opt_code(on) != 2 || opt_code(of_) != 0 || opt_code(Opt<bool>::Some { v: true }) != 1 {
        return 70
    }

    var g: bool? = null
    if !is_none(g) || code(pass(g)) != 2 {
        return 71
    }

    g = true
    if is_none(g) || code(pass(g)) != 1 {
        return 72
    }

    return 0
}

eval fn folded() -> i32 {
    var n: bool? = null
    var t: bool? = true
    var f: bool? = false
    if code_e(n) != 2 || code_e(t) != 1 || code_e(f) != 0 {
        return 1
    }

    var a = t
    a = n
    if code_e(a) != 2 || n == f || !(n == n) || !(t == t) {
        return 2
    }

    a = false
    if code_e(a) != 0 {
        return 3
    }

    var nn: (bool?)? = null
    var ns: (bool?)? = n
    if nn == ns || !(nn == nn) || !(ns == ns) {
        return 4
    }

    var k: Tri = Tri::Unknown
    if k != Tri::Unknown || k == Tri::Never {
        return 5
    }

    return 0
}

eval fn code_e(v: bool?) -> i32 {
    if v == null {
        return 2
    }

    return if (v == true) => (1) else => 0
}

eval E_FOLDED: i32   = folded()
var  g_eval:   bool? = E_NULL

fn evals() -> i32 {
    if E_FOLDED != 0 {
        return 80 + E_FOLDED
    }

    var a: bool? = E_NULL
    var b: bool? = E_TRUE
    var c: bool? = E_FALSE
    if code(a) != 2 || code(b) != 1 || code(c) != 0 || code(g_eval) != 2 {
        return 87
    }

    return 0
}

struct Pick { var f: bool?; var g: bool }

fn through() -> i32 {
    // `?.` over an absent and a present receiver
    var none: Pick? = null
    var some: Pick? = Pick { f: true, g: false }
    var a:    bool? = none?.f
    var b:    bool? = some?.f
    var c:    bool? = some?.g
    var d:    bool? = none?.g
    if code(a) != 2 || code(b) != 1 || code(c) != 0 || code(d) != 2 {
        return 101
    }

    // the library's swaps, and an atomic over the one byte
    var x: bool? = true
    var y: bool? = null
    cxx::std::swap(x, y)
    if code(x) != 2 || code(y) != 1 {
        return 102
    }

    var arr: [bool?; 2] = [false, null]
    var sl              = arr[0..2]
    sl.swap(0, 1)
    if code(sl[0]) != 2 || code(sl[1]) != 0 {
        return 103
    }

    var at: cxx::std::#atomic<(bool?)>
    at.store(null)
    if code(at.load()) != 2 {
        return 104
    }

    at.store(false)
    if code(at.load()) != 0 {
        return 105
    }

    if code(at.exchange(true)) != 0 || code(at.load()) != 1 {
        return 106
    }

    return 0
}

fn library() -> i32 {
    var m: {i32: bool?} = {}
    m.insert(1, null)
    m.insert(2, false)
    m.insert(3, true)
    var one   = m.get(1)
    var two   = m.get(2)
    var three = m.get(3)
    if one == null || two == null || three == null {
        return 91
    }

    if code(*one) != 2 || code(*two) != 0 || code(*three) != 1 {
        return 92
    }

    var s = Flags { a: null, b: true, n: 7 }
    if f"{s}" != "Flags { a: null, b: true, n: 7 }" {
        return 93
    }

    return 0
}

fn main() -> i32 {
    var r = locals()
    if r != 0 {
        return r
    }

    r = aggregates()
    if r != 0 {
        return r
    }

    r = enums_and_generics()
    if r != 0 {
        return r
    }

    r = evals()
    if r != 0 {
        return r
    }

    r = through()
    if r != 0 {
        return r
    }

    r = library()
    if r != 0 {
        return r
    }

    return sizes()
}

// --- lit wiring -----------------------------------------------------------
// The nested nullables are S055W ("rarely what you want"): wanted here.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error [

// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe
