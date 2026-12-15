// -finfer-purity: a function that writes memory its caller can read is neither
// pure nor const. Each `w_` writes through one shape (a pointer in a record,
// tuple or enum, a slice, an `@inout` parameter, a captured pointer, a user
// operator, a static) and returns a value the caller ignores, twice. At -O2 a
// purity attribute would let a call go, or two merge, and the count be short.
import std::io
struct Pt { var p: *i32; var k: i32 }
struct In { var a: [i32; 2]; var k: i32 }
enum Ep { A { p: *i32 }, B }
static g: i32 = 0
class W {
    pub var n: i32 = 0
    pub fn W(self) { }
    pub fn op += (self, o: i32) {
        self.n += o
    }

    pub fn op [] (self, i: i32) -> *i32 {
        self.n += 1
        return &self.n
    }

    pub fn op () (self) -> i32 {
        self.n += 1
        return 0
    }
}

@no_inline fn w_pt(p: Pt) -> i32 {
    *p.p += 1
    return 1
}

@no_inline fn w_ptc(const p: Pt) -> i32 {
    *p.p += 1
    return 1
}

@no_inline fn w_sl(s: [i32;]) -> i32 {
    s[0] += 1
    return 1
}

@no_inline fn w_slf(s: [i32;]) -> i32 {
    for *x in s {
        *x += 1
    }

    return 1
}

@no_inline fn w_ep(e: Ep) -> i32 {
    match e {
        case .A(var p) {
            *p += 1
            return 1
        } case .B {
            return 1
        }
    }
}

@no_inline fn w_loc(p: *i32) -> i32 {
    var *q = p
    *q += 1
    return 1
}

@no_inline fn w_tup(t: (*i32, i32)) -> i32 {
    *t.0 += 1
    return 1
}

@no_inline fn w_io(@inout x: In) -> i32 {
    x.a[1] += 1
    return 1
}

@no_inline fn w_ioc(@inout x: i32) -> i32 {
    var *p = &x
    *p += 1
    return 1
}

@no_inline fn w_cl(p: *i32) -> i32 {
    var f = fn () -> i32 {
        *p += 1
        return 1
    }

    return f()
}

@no_inline fn w_op(@inout w: W) -> i32 {
    w += 1
    return 1
}

@no_inline fn w_ix(@inout w: W) -> i32 {
    w[1]
    return 1
}

@no_inline fn w_call(@inout w: W) -> i32 {
    w()
    return 1
}

@no_inline fn w_us(p: unsafe *i32) -> i32 {
    unsafe {
        p[0] += 1
    }

    return 1
}

@no_inline fn w_g() -> i32 {
    g += 1
    return 1
}

@no_inline fn w_gp() -> i32 {
    var *p = &g
    *p += 1
    return 1
}

@no_inline fn w_np(p: *i32?) -> i32 {
    if p? {
        *unwrap!(p) += 1
    }

    return 1
}

@no_inline fn <T> w_gen(p: *T, v: T) -> i32 {
    *p = v
    return 1
}

@no_inline fn w_fv(f: fn(i32) -> i32) -> i32 {
    return f(1)
}

@no_inline fn w_st() -> i32 {
    static c: i32 = 0
    c += 1
    return c
}

@no_inline fn w_sw(@inout a: i32, @inout b: i32) -> i32 {
    var t = a
    a = b
    b = t
    return 1
}

fn main() -> i32 {
    var x             = 0
    var arr: [i32; 2] = [0, 0]
    var s:   [i32;]   = arr[..]
    var p             = Pt { p: &x, k: 0 }
    var d             = w_pt(p)
    d = w_pt(p)
    d = w_ptc(p)
    d = w_ptc(p)
    io::println(f"pt {x}")
    d = w_sl(s)
    d = w_sl(s)
    d = w_slf(s)
    d = w_slf(s)
    io::println(f"sl {arr[0]} {arr[1]}")
    var e = Ep::A { p: &x }
    d = w_ep(e)
    d = w_ep(e)
    d = w_loc(&x)
    d = w_loc(&x)
    d = w_tup((&x, 0))
    d = w_tup((&x, 0))
    io::println(f"ep {x}")
    var i = In { a: [0, 0], k: 0 }
    d = w_io(&i)
    d = w_io(&i)
    d = w_ioc(&x)
    d = w_ioc(&x)
    d = w_cl(&x)
    d = w_cl(&x)
    io::println(f"io {i.a[1]} {x}")
    var w = W()
    d = w_op(&w)
    d = w_op(&w)
    d = w_ix(&w)
    d = w_ix(&w)
    d = w_call(&w)
    d = w_call(&w)
    io::println(f"op {w.n}")
    d = w_us(unsafe (&x as unsafe *i32))
    d = w_us(unsafe (&x as unsafe *i32))
    d = w_g()
    d = w_g()
    d = w_gp()
    d = w_gp()
    d = w_np(&x)
    d = w_np(&x)
    io::println(f"us {x} {g}")
    d = w_gen(&x, 100)
    io::println(f"gen {x}")
    d = w_fv(
        fn (a: i32) -> i32 {
            x += a
            return 1
        },
    )

    d = w_st()
    d = w_st()
    io::println(f"fv {x} {d}")
    var y = 3
    d = w_sw(&x, &y)
    d = w_sw(&x, &y)
    d = w_sw(&x, &y)
    io::println(f"sw {x} {y}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.o0.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.o0.exe --cache-dir %t.d/o0
// RUN: %t.o0.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT:      pt 4
// OUT-NEXT: sl 4 2
// OUT-NEXT: ep 10
// OUT-NEXT: io 2 14
// OUT-NEXT: op 6
// OUT-NEXT: us 18 4
// OUT-NEXT: gen 100
// OUT-NEXT: fv 100 2
// OUT-NEXT: sw 3 100
