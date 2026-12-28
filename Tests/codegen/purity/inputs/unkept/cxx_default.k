ffi "c++" import "cells.hh"

pub fn count() -> i32 {
    return event_count()
}

@no_inline
pub fn plain() -> i32 {
    return called()
}
