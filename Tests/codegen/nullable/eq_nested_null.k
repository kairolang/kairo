// Two null `(T?)?` values are equal when the inner `T?` is tagged. The outer
// null is a spare tag value and leaves the inner payload unwritten, so `==`
// answers from the outer null test and reads no payload. The exit status is
// the number of the first failing case.

type Twice = (i32?)?

fn null_one() -> Twice {
    return null
}

fn held(n: i32) -> Twice {
    var inner: i32? = n
    return inner
}

// Leaves `seed` in the stack the next call's frame takes.
fn poison(seed: i32) -> i32 {
    var a: [i32; 256]
    for var i = 0; i < 256; ++i {
        a[i as usize] = seed
    }

    return a[(seed & 255) as usize]
}

fn run() -> i32 {
    if poison(111) != 111 {
        return 1
    }

    var a = null_one()
    if poison(222) != 222 {
        return 1
    }

    var b = null_one()
    if !(a == b) || a != b {
        return 2
    }

    var none:  i32?  = null
    var inner: Twice = none
    if a == inner || !(inner == inner) || a == held(1) || held(1) == a {
        return 3
    }

    if held(1) == held(2) || !(held(1) == held(1)) {
        return 4
    }

    return 0
}

eval fn folded() -> i32 {
    var none: Twice = null
    var also: Twice = null
    if !(none == also) || none != also {
        return 5
    }

    return 0
}

eval FOLDED: i32 = folded()

fn main() -> i32 {
    if FOLDED != 0 {
        return FOLDED
    }

    return run()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
