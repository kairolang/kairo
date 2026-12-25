ffi "c++" import "cells.hh"

pub fn set(v: i32) {
    set_cell(1, v)
}

@no_inline
pub fn written(x: i32) const -> i32 {
    return at(x)
}

@no_inline
pub fn plain(x: i32) -> i32 {
    return at(x)
}

@no_inline
pub fn kept(x: i32) const -> i32 {
    return x + 1
}
