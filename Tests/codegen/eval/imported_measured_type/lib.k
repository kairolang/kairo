// Imported by use.k, which has another type at each name.
struct Two {
    pub var a: u8
    pub var b: u8
}

pub eval fn same(x: usize) -> usize {
    return x
}

pub eval SIZE:   usize = sizeof Two
pub eval THROUGH       = same(sizeof Two)

pub struct S {
    pub var v: usize = sizeof Two
}
