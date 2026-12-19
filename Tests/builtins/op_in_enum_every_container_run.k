// `x in c` with an enum element on every builtin container: vector, fixed
// array, slice, set, map key, a tuple holding one, and an @open enum. The
// element type is written in some and inferred in others.

enum C { R, G, B }

@open enum O { X = 1, Y = 7 }

fn in_slice(s: [C;]) -> bool {
    return C::G in s
}

fn main() -> i32 {
    var v: [C] = [C::R, C::B]
    if !(C::B in v) || C::G in v {
        return 10
    }

    var inferred = [C::G, C::B]
    if !(C::G in inferred) || C::R in inferred {
        return 11
    }

    var a: [C; 2] = [C::R, C::B]
    if !(C::B in a) || C::G in a {
        return 12
    }

    var arr = [C::R, C::G]
    if !(C::G in arr) || C::B in arr || !in_slice(arr) {
        return 13
    }

    var s: {C} = {C::R}
    if !(C::R in s) || C::B in s {
        return 14
    }

    var m: {C: i32} = {C::G: 1}
    if !(C::G in m) || C::R in m {
        return 15
    }

    var o:  [O] = [O::Y]
    var os: {O} = {O::X}
    if !(O::Y in o) || O::X in o || !(O::X in os) || O::Y in os {
        return 16
    }

    var t: [(C, i32)] = [(C::R, 1)]
    if !((C::R, 1) in t) || (C::R, 2) in t {
        return 17
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe
