// Declares the enum, and picks an overload by a clause that names Eq with
// it while the files of the cycle are typed, so its Eq row is recorded
// before either file is lowered.

import a::*

pub enum P {
    A { v: i32 },
    B,
}

fn <T> kind(const x: T) -> i32 requires T impl Eq {
    return 1
}

fn <T> kind(const x: T) -> i32 requires T impl Ord {
    return 2
}

pub fn pick() -> i32 {
    return kind(P::B) + base()
}

pub fn has_b(const v: [P]) -> bool {
    return P::B in v
}
