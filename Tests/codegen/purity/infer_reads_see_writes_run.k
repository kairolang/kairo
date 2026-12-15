// -finfer-purity: a function that reads memory a caller can change between two
// calls is at most pure, never const. Each `r_` reads through one shape (a
// slice, a vector, a string, a pointer inside a record, tuple, enum or union,
// a static, a `thread` variable, an array parameter); it is called, what it
// reads is written, and it is called again. At -O2 a const verdict would let
// the second call take the first one's result.
import std::io
struct Pt { var p: *i32; var k: i32 }
struct Sl { var s: [i32;]; var k: i32 }
enum Ep { A { p: *i32 }, B }
union Up { var p: unsafe *i32; var n: usize }
class St {
    pub static q: i32 = 1
    pub fn St(self) { }
    pub static fn rd() -> i32 {
        return Self::q
    }

    pub static fn wr(n: i32) {
        Self::q = n
    }
}

thread tl: i32      = 1
static gp: i32      = 1
static ga: [i32; 4] = [1, 2, 3, 4]
@no_inline fn r_slice(s: [i32;]) -> i32 {
    return s[0]
}

@no_inline fn r_cslice(s: [const i32;]) -> i32 {
    return s[0]
}

@no_inline fn r_slen(s: [i32;]) -> i32 {
    return s.size() as i32
}

@no_inline fn r_sl(s: Sl) -> i32 {
    return s.s[0] + s.k
}

@no_inline fn r_vec(const v: [i32]) -> i32 {
    return v[0]
}

@no_inline fn r_vecp(v: *[i32]) -> i32 {
    return (*v)[0]
}

@no_inline fn r_str(const s: string) -> i32 {
    return s.size() as i32
}

@no_inline fn r_strb(const s: string) -> i32 {
    return s.data()[0]
}

@no_inline fn r_pt(p: Pt) -> i32 {
    return *p.p + p.k
}

@no_inline fn r_ptc(const p: Pt) -> i32 {
    return *p.p + p.k
}

@no_inline fn r_tup(t: (*i32, i32)) -> i32 {
    return *t.0 + t.1
}

@no_inline fn r_np(p: *i32?) -> i32 {
    return if (p?) => *unwrap!(p) else => 0
}

@no_inline fn r_ep(e: Ep) -> i32 {
    match e {
        case .A(var p) {
            return *p
        } case .B {
            return 0
        }
    }
}

@no_inline fn r_up(u: Up) -> i32 {
    unsafe {
        return *u.p
    }
}

@no_inline fn r_usz(n: usize) -> i32 {
    unsafe {
        return *(n as unsafe *i32)
    }
}

@no_inline fn r_st() -> i32 {
    return St::rd()
}

@no_inline fn r_tl() -> i32 {
    return tl
}

@no_inline fn r_gp() -> unsafe *i32 {
    return unsafe (&gp as unsafe *i32)
}

@no_inline fn r_ga(i: i32) -> i32 {
    return ga[i]
}

@no_inline fn r_for(const a: [i32; 4]) -> i32 {
    var s = 0
    for x in a {
        s += x
    }

    return s
}

@no_inline fn r_forg() -> i32 {
    var s = 0
    for x in ga {
        s += x
    }

    return s
}

@no_inline fn r_def(p: *i32) -> i32 {
    var *q = p
    return *q
}

@no_inline fn r_pp(p: **i32) -> i32 {
    return **p
}

fn show(const n: string, a: i32, b: i32) {
    io::println(f"{n} {a} {b}")
}

fn main() -> i32 {
    var arr: [i32; 4] = [1, 2, 3, 4]
    var w:   [i32;]   = arr[..]
    var x             = 1
    {
        var a = r_slice(w)
        arr[0] = 5
        show("slice", a, r_slice(w))
    }

    {
        var a = r_cslice(arr[..])
        arr[0] = 6
        show("cslice", a, r_cslice(arr[..]))
    }

    {
        var s = Sl { s: w, k: 1 }
        var a = r_sl(s)
        arr[0] = 7
        show("sl", a, r_sl(s))
    }

    {
        var a = r_for(arr)
        arr[2] = 70
        show("for", a, r_for(arr))
    }

    {
        var a = r_forg()
        ga[2] = 70
        show("forg", a, r_forg())
    }

    {
        var a = r_ga(1)
        ga[1] = 71
        show("ga", a, r_ga(1))
    }

    {
        var v: [i32] = [1, 2]
        var a        = r_vec(v)
        v[0] = 5
        show("vec", a, r_vec(v))
        a    = r_vecp(&v)
        v[0] = 8
        show("vecp", a, r_vecp(&v))
    }

    {
        var s = "ab".copy()
        var a = r_str(s)
        s += "c"
        show("str", a, r_str(s))
        a = r_strb(s)
        s = "zz"
        show("strb", a, r_strb(s))
    }

    {
        var p = Pt { p: &x, k: 0 }
        var a = r_pt(p)
        x = 2
        show("pt", a, r_pt(p))
        a = r_ptc(p)
        x = 3
        show("ptc", a, r_ptc(p))
    }

    {
        var t = (&x, 0)
        var a = r_tup(t)
        x = 4
        show("tup", a, r_tup(t))
    }

    {
        var a = r_np(&x)
        x = 5
        show("np", a, r_np(&x))
    }

    {
        var e = Ep::A { p: &x }
        var a = r_ep(e)
        x = 6
        show("ep", a, r_ep(e))
    }

    {
        var u: Up
        u.p = unsafe (&x as unsafe *i32)
        var a = r_up(u)
        x = 7
        show("up", a, r_up(u))
    }

    {
        var n = unsafe (&x as unsafe *i32 as usize)
        var a = r_usz(n)
        x = 8
        show("usz", a, r_usz(n))
    }

    {
        var a = r_st()
        St::wr(9)
        show("st", a, r_st())
    }

    {
        var a = r_tl()
        tl = 9
        show("tl", a, r_tl())
    }

    {
        var a = unsafe *r_gp()
        gp = 9
        show("gp", a, unsafe *r_gp())
    }

    {
        var a = r_def(&x)
        x = 9
        show("def", a, r_def(&x))
    }

    {
        var *y = &x
        var a  = r_pp(&y)
        x = 10
        show("pp", a, r_pp(&y))
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.o0.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.o0.exe --cache-dir %t.d/o0
// RUN: %t.o0.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT:      slice 1 5
// OUT-NEXT: cslice 5 6
// OUT-NEXT: sl 7 8
// OUT-NEXT: for 16 83
// OUT-NEXT: forg 10 77
// OUT-NEXT: ga 2 71
// OUT-NEXT: vec 1 5
// OUT-NEXT: vecp 5 8
// OUT-NEXT: str 2 3
// OUT-NEXT: strb 97 122
// OUT-NEXT: pt 1 2
// OUT-NEXT: ptc 2 3
// OUT-NEXT: tup 3 4
// OUT-NEXT: np 4 5
// OUT-NEXT: ep 5 6
// OUT-NEXT: up 6 7
// OUT-NEXT: usz 7 8
// OUT-NEXT: st 1 9
// OUT-NEXT: tl 1 9
// OUT-NEXT: gp 1 9
// OUT-NEXT: def 8 9
// OUT-NEXT: pp 9 10
