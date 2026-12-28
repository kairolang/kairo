var made = 0

pub fn count() -> i32 {
    return made
}

/// Counts the conversions to `i32`.
pub struct Wide {
    pub var v: i32

    @implicit
    pub fn op as (const self) -> i32 {
        made += 1
        return self.v
    }
}

/// Converts and does nothing else.
pub struct Plain {
    pub var v: i32

    @implicit
    @pure
    pub fn op as (const self) -> i32 {
        return self.v
    }
}

fn wide() const -> Wide {
    return Wide { v: 1 }
}

fn same(n: i32) const -> i32 {
    return n
}

pub struct Braces {
    pub var c: i32 = Wide { v: 1 }
    pub var w: i32 = 1
}

pub struct Called {
    pub var c: i32 = wide()
    pub var w: i32 = 1
}

pub struct Argument {
    pub var c: i32 = same(wide())
    pub var w: i32 = 1
}

pub struct Element {
    pub var c: [i32; 2] = [wide(), 2]
    pub var w: i32      = 1
}

pub struct Nested {
    pub var c: Called = Called {}
    pub var w: i32    = 1
}

pub struct <T> Generic {
    pub var c: i32 = wide()
    pub var w: i32 = 1
}

pub class Base { pub var c: i32 = wide() }

pub class Inherits derives Base { pub var w: i32 = 1 }

pub enum Shape {
    Dot,
    Circle { r: i32 },
}

pub struct Payload {
    pub var c: Shape = Shape::Circle { r: wide() }
    pub var w: i32   = 1
}

pub struct Kept {
    pub var c: i32 = Plain { v: 1 }
    pub var w: i32 = 1
}

pub thread per_thread: i32 = Wide { v: 1 }

@no_inline
pub fn omitted(n: i32 = wide()) const -> i32 {
    return n
}
