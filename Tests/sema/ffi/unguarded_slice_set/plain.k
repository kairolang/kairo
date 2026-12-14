// Corpus for plain_first.k and clock_first.k: an unguarded ffi import.
ffi "c++" import "plain.h" as c

pub fn one() -> i32 {
    return c::plain_one()
}
