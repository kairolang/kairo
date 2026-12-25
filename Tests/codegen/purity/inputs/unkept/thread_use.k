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

@pure
@no_inline
pub fn written() -> i32 {
    return late
}

@pure
@no_inline
pub fn of_cxx() -> i32 {
    return counted
}

@no_inline
pub fn plain() -> i32 {
    return late
}

@pure
@no_inline
pub fn kept(x: i32) -> i32 {
    return x + 1
}
