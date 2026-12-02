// Driven by ../scoped_no_import.k: `__builtin_set_scoped_allocator`
// written by hand needs no import, like every other `__builtin_` intrinsic,
// beside the attribute's guard in the same file.
static buf: [u8; 64]
class Bump {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 { unsafe { return &buf[0] as unsafe *u8 } }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { }
    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return false }
    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 { return ptr }
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return Bump::alloc(size, align) }
    pub static fn enter() -> usize { return 0 }
    pub static fn leave(m: usize) { }
    pub static fn range() -> (unsafe *u8, unsafe *u8) { unsafe { return (&buf[0] as unsafe *u8, (&buf[0] as unsafe *u8) + 64) } }
}

@set_scoped_allocator(Bump)
fn scoped() { }

fn main() -> i32 {
    var s = __builtin_set_scoped_allocator<Bump>()
    scoped()
    return 0
}
