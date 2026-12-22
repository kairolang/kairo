// Fixture: a shared library that opens allocator scopes.
static pool: [u8; 4096]

class Bump {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        unsafe {
            return &pool[0] as unsafe *u8
        }
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { }
    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool {
        return false
    }

    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        return &null
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        return Bump::alloc(size, align)
    }

    pub static fn enter() -> usize {
        return 0
    }

    pub static fn leave(m: usize) { }

    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        unsafe {
            var unsafe *lo = &pool[0] as unsafe *u8
            return (lo, lo + 4096)
        }
    }
}

@allocator(Bump)
fn nest(n: i32) -> usize {
    if n > 1 {
        return nest(n - 1)
    }

    return @alloc(size: 64, align: 8) as usize
}

// 40 scopes deep, and the block stays out: a chunk and a retired frame
ffi "c" fn use_scopes() {
    nest(40)
}
