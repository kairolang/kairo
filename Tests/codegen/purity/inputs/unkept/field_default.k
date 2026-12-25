var made = 0

pub fn count() -> i32 {
    return made
}

fn next() -> i32 {
    made += 1
    return made
}

pub struct D {
    pub var x: i32 = next()
    pub var y: i32 = 0
}

pub struct Outer { pub var d: D }

pub var level = 3

pub struct Level { pub var v: i32 = level }

@pure
@no_inline
pub fn written() -> i32 {
    var d = D { y: 1 }
    return d.x
}

@pure
@no_inline
pub fn by_a_call() -> i32 {
    var d = D()
    return d.x
}

@pure
@no_inline
pub fn in_a_field() -> i32 {
    return Outer {}.d.x
}

@no_inline
pub fn of_a_global() const -> i32 {
    return Level {}.v
}

@no_inline
pub fn plain() -> i32 {
    var d = D { y: 1 }
    return d.x
}

@pure
@no_inline
pub fn kept(x: i32) -> i32 {
    return x + 1
}
