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

fn some() const -> i32? {
    return 4
}

pub struct Must { pub var v: i32 = unwrap!(some()) }

pub enum Hue derives i32 {
    Red   = 1,
    Green = 4,
}

pub struct Tinted { pub var h: Hue = unwrap!(some()) as Hue }

pub class Base {
    pub var v: i32 = 1

    pub virtual fn kind(const self) -> i32 {
        return 1
    }
}

pub class Derived derives Base {
    pub override fn kind(const self) -> i32 {
        return 2
    }
}

pub var held = Derived {}

@pure
fn base() -> *Base {
    return &held
}

pub struct Narrowed { pub var d: *Derived = base() as *Derived }

@no_inline
pub fn plain() -> i32 {
    var d = D { y: 1 }
    return d.x
}
