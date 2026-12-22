// A `bool?` keeps its value where the compiler stores it for the program: a
// generator's frame, a closure's capture, a default argument, the result of a
// function that may panic, an `ffi "c"` parameter, result and struct field, and
// a packed or aligned record. The exit status is the number of the first failing
// case.

ffi "c" struct Wire { var a: u8; var f: bool?; var b: u32 }

@packed struct Packed { var a: u8; var f: bool?; var b: u64; var g: bool? }

@align(16) struct Aligned { var f: bool?; var g: bool? }

fn code(v: bool?) -> i32 {
    if v == null {
        return 2
    }

    return if (v == true) => (1) else => 0
}

fn dflt(v: bool? = null, w: bool? = true) -> i32 = code(v) * 10 + code(w)

fn held_across() -> yield bool? {
    var held: bool? = null
    yield held
    held = true
    yield held
    held = false
    yield held
}

fn may(n: i32) panic -> bool? {
    if n == 9 {
        panic "nine"
    }

    if n == 0 {
        return null
    }

    return n == 1
}

fn tried(n: i32) -> i32 {
    try {
        return code(may(n))
    } catch e: string {
        return 7
    }
}

ffi "c" fn bn_flip(v: bool?) -> bool? {
    if v == null {
        return null
    }

    return v == false
}

ffi "c" fn bn_wire(w: Wire) -> Wire {
    var out = w
    out.f = bn_flip(w.f)
    return out
}

fn generators() -> i32 {
    var seen: i32 = 0
    for v in held_across() {
        seen = seen * 3 + code(v)
    }

    return if (seen == 2 * 9 + 1 * 3) => (0) else => 1
}

fn closures() -> i32 {
    var n: bool? = null
    var t: bool? = true
    var f = fn () |n, t| -> i32 {
        return code(n) * 10 + code(t)
    }

    return if (f() == 21) => (0) else => 2
}

fn records() -> i32 {
    var w = Wire { a: 3, f: null, b: 4 }
    if code(bn_wire(w).f) != 2 || bn_wire(w).b != 4 {
        return 5
    }

    w.f = true
    if code(bn_wire(w).f) != 0 || code(bn_flip(false)) != 1 || code(bn_flip(null)) != 2 {
        return 6
    }

    var p = Packed { a: 1, f: false, b: 2, g: null }
    if sizeof Packed != 11 || code(p.f) != 0 || code(p.g) != 2 || p.b != 2 {
        return 7
    }

    p.g = true
    p.f = null
    if code(p.f) != 2 || code(p.g) != 1 || p.a != 1 || p.b != 2 {
        return 8
    }

    var x = Aligned { f: null, g: false }
    if sizeof Aligned != 16 || code(x.f) != 2 || code(x.g) != 0 {
        return 9
    }

    return 0
}

fn main() -> i32 {
    var r = generators()
    if r != 0 {
        return r
    }

    r = closures()
    if r != 0 {
        return r
    }

    if dflt() != 21 || dflt(true) != 11 || dflt(false, null) != 2 {
        return 3
    }

    if tried(0) != 2 || tried(1) != 1 || tried(2) != 0 || tried(9) != 7 {
        return 4
    }

    return records()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe
