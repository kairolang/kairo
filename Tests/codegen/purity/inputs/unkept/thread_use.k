ffi "c++" import "cells.hh"

var made = 0

pub fn count() -> i32 {
    return made
}

fn next() -> i32 {
    made += 1
    return made
}

pub thread late: i32 = next()

@no_inline
pub fn plain() -> i32 {
    return late
}
