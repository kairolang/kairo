// Fixture: a scoped bump allocator over one static buffer that counts its
// frees, and the two shapes that make the scope stack allocate, for the
// thread-exit tests. The buffer wraps around, every test is done with a block
// long before it is handed out again.
import builtin::base::alloc::*
import std::io::println

eval POOL: usize = 1048576

pub static pool:   [u8; 1048576]
pub static cursor: usize
pub static freed:  i32           = 0

pub class Bump {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        var at = align_up(cursor, align)
        if at + size > POOL {
            at = 0
        }

        cursor = at + size
        unsafe {
            return (&pool[0] as unsafe *u8) + at
        }
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        freed += 1
    }

    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool {
        return false
    }

    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        return realloc_by_copy<Bump>(ptr, o, n, align)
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
            return (lo, lo + POOL)
        }
    }
}

/// A block that outlives its scope, so the closed frame goes to the thread's
/// retired list.
@allocator(Bump)
pub fn keep() -> usize {
    return @alloc(size: 64, align: 8) as usize
}

/// n scopes open at once, one block made and freed in the deepest: past 16 the
/// stack allocates a chunk.
@allocator(Bump)
pub fn nest(n: i32) {
    if n > 1 {
        nest(n - 1)
        return
    }

    var unsafe *p = @alloc(size: 32, align: 8)
    unsafe {
        @free(size: 32, align: 8) p
    }
}

pub fn check(c: bool, what: string) {
    if !c {
        println(f"FAIL: {what}")
        __builtin_abort()
    }
}
