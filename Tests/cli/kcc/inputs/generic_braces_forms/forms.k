/// Numbers that each declaration of a record works out in its own type.
interface Add {
    fn op + (const self, const o: Self) -> Self
}

fn <T impl Add> twice(t: T) -> T {
    return t + t
}

struct <T> Whole { pub var v: T; pub var k: i32; pub var s: i64 }
struct <T> Whole<*T> { pub var v: *T; pub var k: i64; pub var s: i32 }
struct <T> Part { pub var v: T; pub var k: i32; pub var l: [i32; 2] }
struct <T> Part<*T> { pub var v: *T; pub var k: f64; pub var l: [f64; 2] }

pub fn <T> whole(t: T, n: i32, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: n + (if b => 2 else => 3), s: twice(3) }
}

pub fn <T> part(t: T, n: i32, b: bool) -> Part<T> {
    return Part<T> { l: [n / (if b => 2 else => 3), twice(4)], v: t, k: n / (if b => 2 else => 4) }
}
