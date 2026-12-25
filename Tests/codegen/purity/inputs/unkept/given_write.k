ffi "c++" import "cells.hh"

pub struct Cells {
    pub var p: *i32
    @pure pub fn op [] (const self, i: i32) -> *i32 {
        return self.p
    }
}

@no_inline
pub fn plain(c: Cells) -> i32 {
    c[0] = c[0] + 1
    return 1
}

@pure
@no_inline
pub fn kept(x: i32) -> i32 {
    return x + 1
}
