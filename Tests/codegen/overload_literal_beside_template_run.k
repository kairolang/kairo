// REQUIRES: host-linux
// (an i64 is a C++ `long` there)
//
// An untyped literal in an imported overload set has its C++ type: `1` is an
// int, `3000000000` a long, `1.5` a double. A template takes it as it is, which
// beats a function that converts it; a function of that very type beats the
// template. The header makes the same calls. Each failing check returns its
// number.
//
//   - `1` and `-1` beside `long`, `double`, `unsigned char` and `int`, `1.5`
//     beside `double` and `float`
//   - a literal too large for an int, alone against `unsigned long` too, and
//     `-2147483648`, the negation of one
//   - a usize and `1` that a template takes at `T` and `double`, a conversion,
//     and a function at `size_t` and `int`, both exact to C++
//   - a hex literal from 2^31 to 2^32 - 1, an `unsigned` in C++
//   - a suffixed literal, a bool, a char and a null
//   - `T`, `const T &`, a pack, `T *`, one of two parameters, both of them
//   - a method and a constructor template
//   - a typed value beside each kind
//   - a Kairo set, where a literal takes any type it fits and orders nothing

ffi "c++" import "./overload_literal_beside_template_run.hh"

fn <T> own(x: T) -> i32 {
    return 2
}

fn own(x: i64) -> i32 {
    return 1
}

fn main() -> i32 {
    if cxx_literals() != 1 {
        return 1
    }

    if wide(1) != 2 || wide(-1) != 2 || wide(1i64) != 1 {
        return 2
    }

    if wide(3000000000) != 1 || large(3000000000) != 1 || low(-2147483648) != 2 {
        return 3
    }

    if hex(0xFFFFFFFF) != 1 || hex(0xF000_0000) != 1 || hex(4294967295) != 2 {
        return 16
    }

    if deduced(0xFFFFFFFF) != 2 {
        return 17
    }

    var z: usize = 1
    if worst(z, 1) != 2 {
        return 18
    }

    if real(1) != 2 || real(1.5) != 1 {
        return 4
    }

    if single(1.5) != 2 || single(1.5f32) != 1 {
        return 5
    }

    if same(1) != 1 || narrow(7) != 2 {
        return 6
    }

    if cref(1) != 2 || pack(1) != 2 {
        return 7
    }

    if second(1, 1) != 2 || both(1.5, 1.5) != 2 {
        return 8
    }

    if flag(true) != 1 || letter('a') != 1 {
        return 9
    }

    if pointer(&null) != 1 {
        return 10
    }

    var o = Obj()
    if Obj(1).tag != 2 || o.m(1) != 2 {
        return 11
    }

    var n: i32 = 1
    var l: i64 = 1
    var f: f32 = 1.0
    if cxx_values(n, l, f) != 1 {
        return 12
    }

    if wide(n) != 2 || wide(l) != 1 || real(n) != 2 || single(f) != 1 {
        return 13
    }

    if same(n) != 1 || Obj(n).tag != 2 {
        return 14
    }

    if own(1) != 1 || own(n) != 2 {
        return 15
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=TC --allow-empty
// TC-NOT: {{error|warning}}
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d -fsema-agreement 2>&1 | %FileCheck %s --check-prefix=AGREE --allow-empty
// AGREE-NOT: {{error|I012W}}
// RUN: %t.exe
