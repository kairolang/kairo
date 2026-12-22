// flags.k: `bool?` in a field, a parameter and a result, one and two levels
// deep, and in ADTs a niche fills.
pub struct Flags { pub var a: bool?; pub var b: bool? }

pub type Twice = (bool?)?

pub enum Tri { Known { v: bool }, Unknown, Never }

pub enum <T> Opt { Some { v: T }, None }

// 0 is null, 1 is true, any other false.
pub fn make(n: i32) -> bool? {
    if n == 0 {
        return null
    }

    return n == 1
}

pub fn twice(n: i32) -> Twice {
    if n == 3 {
        return null
    }

    return make(n)
}

pub fn flags() -> Flags = Flags { a: null, b: true }

pub fn some() -> Opt<bool> = Opt<bool>::Some { v: true }

pub fn known(v: bool) -> Tri = Tri::Known { v: v }

pub fn code(v: bool?) -> i32 {
    if v == null {
        return 2
    }

    return if (v == true) => (1) else => 0
}

pub fn put(p: *(bool?), v: bool?) {
    *p = v
}
