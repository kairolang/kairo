// A library that sets the program's global allocator, one that counts.

import builtin::base::alloc::*

static n: i32 = 0

class Counting {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        n += 1
        return System::alloc(size, align)
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        System::free(ptr, size, align)
    }

    pub static fn resize(ptr: unsafe *u8, o: usize, nn: usize, align: usize) -> bool {
        return nn <= o
    }

    pub static fn realloc(ptr: unsafe *u8, o: usize, nn: usize, align: usize) -> unsafe *u8 {
        return realloc_by_copy<Counting>(ptr, o, nn, align)
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        return System::alloc_zeroed(size, align)
    }
}

@global_allocator(Counting)

@export("lib_count")
ffi "c" fn lib_count() -> i32 {
    return n
}
