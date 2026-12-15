// `<=>` on two floats gives an `Ordering` at every width, as it does on
// two integers, and a NaN operand answers `Equal`: the answer the same
// operator gives through an `Ord` bound. Read through `==`, `match`, `as
// i8`, a returned value and a memberwise `impl Ord`; an operand with an
// effect runs once.

struct Reading impl Eq, Ord {
    var id:    i32
    var value: f64
}

fn cmp(a: f64, b: f64) -> Ordering {
    return a <=> b
}

fn <T impl Ord> bounded(a: T, b: T) -> Ordering {
    return a <=> b
}

var calls = 0

fn bump() -> f32 {
    calls += 1
    return calls as f32
}

eval FOLDED = (1.5 <=> 0.5) == Ordering::Greater

fn main() -> i32 {
    if cmp(1.0, 2.0) != Ordering::Less {
        return 1
    }

    if cmp(2.0, 1.0) != Ordering::Greater {
        return 2
    }

    if cmp(2.0, 2.0) != Ordering::Equal || cmp(0.0, -0.0) != Ordering::Equal {
        return 3
    }

    var zero = 0.0
    var nan  = zero / zero
    if cmp(nan, 1.0) != Ordering::Equal || cmp(1.0, nan) != Ordering::Equal {
        return 4
    }

    if cmp(nan, nan) != bounded(nan, nan) || cmp(1.0, 2.0) != bounded(1.0, 2.0) {
        return 5
    }

    var o = 3.5f32 <=> 2.5f32
    var m = match o {
        case Ordering::Greater => 0
        default => 1
    }

    if m != 0 {
        return 6
    }

    if ((1.0 <=> 2.0) as i8) != -1 {
        return 7
    }

    if (bump() <=> 5.0f32) != Ordering::Less || calls != 1 {
        return 8
    }

    var h: f16    = 1.5
    var b: bf16   = 1.5
    var q: f128   = 1.5
    var w: f256   = 1.5
    var v: f256   = 2.5
    var e: f8e4m3 = 1.5
    var f: f8e4m3 = 2.5
    if (h <=> h) != Ordering::Equal || (b <=> b) != Ordering::Equal {
        return 9
    }

    if (q <=> q) != Ordering::Equal || (w <=> v) != Ordering::Less {
        return 10
    }

    if (e <=> f) != Ordering::Less || (f <=> e) != Ordering::Greater {
        return 11
    }

    if (e <=> 2.0f32) != Ordering::Less || (2.0f32 <=> e) != Ordering::Greater {
        return 12
    }

    var r = Reading { id: 1, value: 1.5 }
    var s = Reading { id: 1, value: 2.5 }
    if (r <=> s) != Ordering::Less || (s <=> r) != Ordering::Greater || !(r < s) {
        return 13
    }

    if !FOLDED {
        return 14
    }

    return 42
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 42
