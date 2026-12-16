// The elements of a type pack with nothing written in the call, beside the
// same call with its types written: none, one and many arguments, mixed
// types, a pack after a leading parameter, a forwarded pack, and a class whose
// construction infers its pack.

fn <T> size_one(x: T) -> usize {
    return sizeof T
}

fn <...T> sizes(...xs: T) -> usize {
    var out: usize = 0
    for x in xs {
        out = out * 100 + size_one(x)
    }

    return out
}

fn <A, ...T> lead(a: A, ...xs: T) -> usize {
    return size_one(a) * 1000000 + sizes(xs...)
}

fn <...T> forward(...xs: T) -> usize {
    return sizes(xs...)
}

fn <A, ...T> forward_lead(a: A, ...xs: T) -> usize {
    return lead(a, xs...)
}

fn <...T> text(...xs: T) -> string {
    var out = ""
    for x in xs {
        out += f"{x};"
    }

    return out
}

fn <U> through(u: U) -> usize {
    return sizes(u, 1 as i64)
}

class Box {
    fn <...T> sizes(self, ...xs: T) -> usize {
        return lead(0 as u8, xs...)
    }
}

class <...E> Row {
    var n: usize = 0

    fn Row(self, ...xs: E) {
        self.n = sizes(xs...)
    }
}

class <A, ...E> Head {
    var n: usize = 0

    fn Head(self, a: A, ...xs: E) {
        self.n = lead(a, xs...)
    }
}

fn functions(small: i32, tiny: u8) -> i32 {
    if sizes() != 0 || sizes(small) != 4 || sizes(1) != 4 {
        return 1
    }

    if sizes(small, tiny, true, 1.5) != 4010108
        || sizes<i32, u8, bool, f64>(small, tiny, true, 1.5) != 4010108 {
        return 2
    }

    if text(small, "two", tiny, 'c') != "7;two;3;c;" {
        return 3
    }

    if lead(tiny) != 1000000 || lead<u8>(tiny) != 1000000 {
        return 4
    }

    if lead(1 as i64, small, tiny) != 8000401 || lead<i64, i32, u8>(1, small, tiny) != 8000401 {
        return 5
    }

    if forward() != 0 || forward(small, tiny) != 401 || forward<i32, u8>(small, tiny) != 401 {
        return 6
    }

    if forward_lead(tiny, small, 2 as i64) != 1000408 {
        return 7
    }

    if through(tiny) != 108 || through<u8>(tiny) != 108 {
        return 8
    }

    return if Box().sizes(small, tiny) == 1000401 => 0 else => 9
}

fn classes(small: i32, tiny: u8) -> i32 {
    if Row().n != 0 || Row(small).n != 4 || Row<i32>(small).n != 4 {
        return 10
    }

    var a                = Row(small, tiny)
    var b: Row<i32, u8>  = Row(small, tiny)
    var c                = Row<i32, u8>(small, tiny)
    if a.n != 401 || b.n != 401 || c.n != 401 {
        return 11
    }

    if Head(tiny).n != 1000000 || Head(tiny, small, true).n != 1000401 {
        return 12
    }

    return if Head<u8, i32, bool>(tiny, small, true).n == 1000401 => 0 else => 13
}

fn main() -> i32 {
    var small: i32 = 7
    var tiny:  u8  = 3
    var r          = functions(small, tiny)
    if r != 0 {
        return r
    }

    r = classes(small, tiny)
    if r != 0 {
        return r
    }

    // the variables stay the caller's
    return if small == 7 && tiny == 3 => 0 else => 14
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
