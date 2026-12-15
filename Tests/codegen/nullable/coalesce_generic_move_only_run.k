// `??` in a generic body takes the value out of its operands as a transfer
// does: an instance whose type cannot be copied moves them at their last use,
// and one that copies sees the same values.

fn <T> pick(p: T?, d: T) -> T {
    return p ?? d
}

fn <T> chain(a: T?, b: T?, d: T) -> T {
    return a ?? b ?? d
}

fn <T> first(a: T?, b: T?) -> T? {
    return a ?? b
}

fn <T> twice(p: T?, d: T) -> T {
    var out = p ?? d
    return out
}

// read again: a copy, at an instance that can
fn <T impl Eq> kept(p: T?, d: T) -> bool {
    var a = p ?? d
    var b = p ?? d
    return a == b
}

fn main() -> i32 {
    var s:    string? = "abc"
    var none: string? = null
    if pick(s, "z") != "abc" || pick(none, "z") != "z" {
        return 1
    }

    var a: string? = null
    var b: string? = "second"
    if chain(a, b, "last") != "second" {
        return 2
    }

    var v: [i32]? = [1, 2, 3]
    if twice(v, [4]).size() != 3 {
        return 3
    }

    var x: string? = null
    var y: string? = "y"
    if (first(x, y) ?? "none") != "y" {
        return 4
    }

    var n: i32? = 5
    return if (pick(n, 6) == 5 && pick<i32>(null, 6) == 6 && kept(n, 7)) => (0) else => 5
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
