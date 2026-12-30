// A generic record whose methods far_more.k specializes, and a generic
// function it specializes under an `eval if`.
@pure
pub fn <T> pick(x: i32) -> i32 {
    return x
}

pub class <T> Shape {
    pub var v: i32 = 0

    @pure
    pub fn size(const self) -> i32 {
        return 1
    }

    @pure
    pub static fn twice(x: i32) -> i32 {
        return x * 2
    }

    @pure
    pub fn <U> sides(const self) -> i32 {
        return 1
    }
}
