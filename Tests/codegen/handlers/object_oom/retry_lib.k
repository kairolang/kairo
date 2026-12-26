// Built as a shared library by shared_optimized.k. Its first two allocations
// fail, so what it does next depends on how the library was compiled.

import builtin::base::alloc::*

static fails_left: i32 = 2

class Flaky {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        if fails_left > 0 {
            fails_left -= 1
            return &null
        }

        return System::alloc(size, align)
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        System::free(ptr, size, align)
    }
}

ffi "c" {
    pub fn lib_make() -> i32 {
        var *p = @create(in: Flaky) i32(41)
        var r  = *p
        @destroy(in: Flaky) p
        return r
    }
}
