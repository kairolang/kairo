// `x in c` with a nullable element: a value, a null variable and the `null`
// literal, on a vector, fixed array, slice and a pointer nullable. The
// element type is written in some and inferred in others.

fn in_slice(s: [i32?;]) -> bool {
    return null in s
}

fn main() -> i32 {
    var none: i32?   = null
    var one:  i32?   = 1
    var two:  i32?   = 2
    var v:    [i32?] = [1, null]
    if !(none in v) || !(one in v) || two in v {
        return 10
    }

    if !(null in v) || !(1 in v) || 2 in v {
        return 11
    }

    var full: [i32?] = [1, 2]
    if null in full || !(two in full) {
        return 12
    }

    var inferred = [none, one]
    if !(none in inferred) || !(one in inferred) || two in inferred {
        return 13
    }

    var a: [i32?; 2] = [1, null]
    if !(null in a) || !(one in a) || two in a {
        return 14
    }

    if !in_slice(v) || in_slice(full) {
        return 15
    }

    var x           = 5
    var p:  *i32?   = &x
    var q:  *i32?   = null
    var ps: [*i32?] = [p]
    if !(p in ps) || q in ps {
        return 16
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
