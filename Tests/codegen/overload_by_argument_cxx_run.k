// An imported overload set is ranked argument by argument, as C++ ranks it: the
// overload that takes every argument at least as well and one better is called,
// before a non-template beats a template. Every check compares the call with the
// same call written in the header. Each failing check returns its number.
//
//   - `T` exact beside `long` for an i32, with a second argument both convert
//   - the same with two plain functions
//   - a promotion beside a conversion: i16 to `int`, `char` to `unsigned`, f32
//     to `double`, and through `const T &`
//   - `const Derived *` beside `const Base *`
//   - a C variadic tail, and a parameter with a default the call leaves out
//   - methods, constructors, `operator()`, a member operator, and a member
//     beside a free operator

ffi "c++" import "./overload_by_argument_cxx_run.hh"

fn main() -> i32 {
    var n: i32  = 1
    var h: i16  = 1
    var f: f32  = 1.0
    var c: char = 'a'
    var d       = Derived()

    if gen(n, n) != 1 || cxx_gen(n) != 1 {
        return 1
    }

    if two(n, n) != 1 || cxx_two(n) != 1 {
        return 2
    }

    if prom(h) != 1 || cxx_prom(h) != 1 {
        return 3
    }

    if uprom(c) != 1 || cxx_uprom(c) != 1 {
        return 4
    }

    if fprom(f) != 1 || cxx_fprom(f) != 1 {
        return 5
    }

    if rprom(h, h) != 1 || cxx_rprom(h) != 1 {
        return 6
    }

    if qual(unsafe &d, n) != 1 || cxx_qual(unsafe &d, n) != 1 {
        return 7
    }

    if tail(n, n) != 1 || cxx_tail(n) != 1 {
        return 8
    }

    if dflt(n, n) != 1 || cxx_dflt(n) != 1 {
        return 9
    }

    var o = Obj()
    if Obj(n, n).tag != 1 || cxx_ctor(n) != 1 {
        return 10
    }

    if o.gen(n, n) != 1 || o.two(n, n) != 1 || o.prom(h) != 1 {
        return 11
    }

    if o(n, n) != 1 || o + h != 1 {
        return 12
    }

    if Rhs() - h != 2 || cxx_minus(h) != 2 {
        return 13
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=TC --allow-empty
// TC-NOT: {{error|warning}}
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
