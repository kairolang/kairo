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
//   - `size_t` for a usize
//   - `(T, T)` for an i64 and `1` or an f32 and `1.5`, by value and by
//     reference, `(T, T, T)`, and `(T *, T *)` for a pointer and a null: no
//     candidate to C++ beside another overload, one that takes the `1` by
//     `...` included. The same where the call writes, or the object gives,
//     another parameter of the template
//   - `(T, T &)` for an i32 and `1`, which binds no `T &`
//   - `(T, T)` for an f64 and `1` where it is the only one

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

    var z: usize = 1
    if size(z) != 2 || cxx_size(z) != 2 {
        return 14
    }

    var w: i64 = 1
    var r: f64 = 1.0
    if same(w, 1) != 2 || cxx_same(w) != 2 || alone(r, 1) != 1 {
        return 15
    }

    if ptrs(unsafe &n, &null) != 2 || cxx_ptrs(unsafe &n) != 2 {
        return 16
    }

    if three(h, h, 1) != 2 || cxx_three(h) != 2 {
        return 17
    }

    if byref(h, 1) != 2 || cxx_byref(h) != 2 {
        return 18
    }

    if flt(f, 1.5) != 2 || cxx_flt(f) != 2 {
        return 19
    }

    if dots(h, 1) != 2 || cxx_dots(h) != 2 {
        return 20
    }

    var held = Holder<i16>()
    if part<i32>(f, 1.5) != 2 || cxx_part(f) != 2 {
        return 21
    }

    if held.two(f, 1.5) != 2 || cxx_two(f) != 2 {
        return 22
    }

    if held.two(n, 1) != 1 || cxx_two_int(n) != 1 {
        return 23
    }

    if held.ptr(unsafe &n, &null) != 2 || cxx_ptr(unsafe &n) != 2 {
        return 24
    }

    if held.own(1, n) != 1 || Holder<i16>::own(held, 1, n) != 1 || cxx_own(n) != 1 {
        return 25
    }

    if link(node(), &null) != 2 || cxx_link() != 2 {
        return 26
    }

    if call(n, &null) != 2 || cxx_call(n) != 2 {
        return 27
    }

    if lref(n, 1) != 2 || cxx_lref(n) != 2 {
        return 28
    }

    if part_lref<i32>(n, 1) != 2 || cxx_part_lref(n) != 2 {
        return 29
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=TC --allow-empty
// TC-NOT: {{error|warning}}
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d -fsema-agreement 2>&1 | %FileCheck %s --check-prefix=AG --allow-empty
// AG-NOT: I012W
// RUN: %t.exe
