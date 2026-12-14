// Built with `avx2` in a baseline build. Its `inline` function names a
// header function only the line's level declares, so the function is built
// once, in this file's line object, and every importer calls it there.

@set_file_target("avx2")

ffi "c" import "kernels.h"

pub inline fn twice(x: f32) -> f32 {
    return twice_avx2(x)
}

/// calls `twice` inside the file too: one body serves both.
pub fn four_times(x: f32) -> f32 {
    return twice(twice(x))
}
