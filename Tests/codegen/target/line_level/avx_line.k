// A file built with `avx2` in a baseline build: its headers are read at the
// line's level, so the header an `eval if` on the line's feature macro
// imports is there, with its types and functions, and a header's own macros
// follow the level.

@set_file_target("avx2")

ffi "c" import "level.h"

eval if defined!(__AVX2__) {
    ffi "c" import "immintrin.h"

    pub fn s(a: *const __m256i) -> i32 {
        return 0
    }

    pub fn entry() -> i32 {
        var v = _mm256_set1_epi32(-1)
        return s(&v) + _mm256_movemask_epi8(v)
    }
}

eval if defined!(LEVEL_AVX2) {
    pub eval LEVEL: i32 = 2
} else {
    pub eval LEVEL: i32 = 0
}
