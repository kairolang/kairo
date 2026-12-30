// Imported by main.k: written promises, one that passes through an inferred
// verdict and two that call written promises only.
import helper

pub fn sq(x: i32) const -> i32 {
    return x * x
}

pub fn wrapped(x: i32) const -> i32 {
    return helper::plain(x)
}

pub fn kept(x: i32) const -> i32 {
    return sq(x) + 1
}
