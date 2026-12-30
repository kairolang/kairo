// An imported overload whose parameters are a C type that shares its Kairo type
// with another one is called as Kairo resolved it: the arguments have the C type
// of the parameters, so C++ does not prefer a template to it. A check with a `cxx_`
// function compares the call with the same call written in the header. Each failing
// check returns its number

ffi "c++" import "./overload_c_alias_cxx_run.hh"

fn <T impl Copy> filled(x: T, n: i32) -> i64 {
    var b = Box<T>()
    b.put(n)
    b.put_ref(n)
    b.half(n)
    return b.get()
}

fn main() -> i32 {
    var h: i16 = 1
    var n: i32 = 1
    if value(h, n, n) != 2 || cxx_value(h, n) != 2 {
        return 1
    }

    if wide(h, n, n) != 2 || cxx_wide(h, n) != 2 {
        return 2
    }

    var uh: u16 = 1
    var un: u32 = 1
    if uwide(uh, un) != 2 || cxx_uwide(uh, un) != 2 {
        return 3
    }

    if cref(h, n) != 2 || cxx_cref(h, n) != 2 {
        return 4
    }

    if wcref(h, n) != 2 || cxx_wcref(h, n) != 2 {
        return 5
    }

    var f: f32 = 1.0
    var r: f64 = 1.0
    if real(f, r) != 2 || cxx_real(f, r) != 2 {
        return 6
    }

    if Set(h, n).tag != 2 || cxx_made(h, n) != 2 {
        return 7
    }

    var o = Set()
    if o.wide(h, n) != 2 || cxx_member(h, n) != 2 {
        return 8
    }

    var a: i16 = -4
    var b: i32 = 3
    if sum(a, b, b, a) != -3674 {
        return 9
    }

    var k: i8 = 1
    if rref(h + 0, n + 0) * 10 + lrref(h + 0, n + 0) != 22
        || rref(h, k) * 10 + lrref(h, k) != 22
        || cxx_rref(h, n) != 22 {
        return 10
    }

    var c = Cells()
    if wide(c.whole(), c.half(), c.whole()) != 2
        || value(c.whole(), c.half(), c.whole()) != 2
        || cxx_refs(&c) != 22 {
        return 11
    }

    // `a` is an i16 here and names nothing in the header's `decltype(a)`
    if after(a, 100000) != 99960 || lafter(a, 100000) != 99960 {
        return 12
    }

    if filled(1.5, b) != 9 {
        return 13
    }

    var g: fn(i64, i64) -> i64 = after
    if g(1, 5) != 15 {
        return 14
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d -fsema-agreement 2>&1 | %FileCheck %s --check-prefix=AG --allow-empty
// AG-NOT: I012W
// RUN: %t.exe
