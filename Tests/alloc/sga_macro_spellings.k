// The global-allocator define has two spellings: __KAIRO_GLOBAL_ALLOCATOR_SET__
// and the older __KAIRO_GLOBAL_ALLOCATOR_SET. A -D of either, written by hand,
// selects the user allocator the way --global-allocator-set does, and the
// driver defines both for the files it compiles.
import builtin::base::alloc::*
static n: i32 = 0
class Counting {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 { n += 1; return System::alloc(size, align) }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { System::free(ptr, size, align) }
    static fn resize(ptr: unsafe *u8, o: usize, nn: usize, align: usize) -> bool { return nn <= o }
    static fn realloc(ptr: unsafe *u8, o: usize, nn: usize, align: usize) -> unsafe *u8 { return realloc_by_copy<Counting>(ptr, o, nn, align) }
    static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return System::alloc_zeroed(size, align) }
}
@set_global_allocator(Counting)
fn main() -> i32 {
    var *p = @create i64(1i64)
    destroy<i64>(p)
    eval if defined!(__KAIRO_GLOBAL_ALLOCATOR_SET__) && defined!(__KAIRO_GLOBAL_ALLOCATOR_SET) {
        return n
    }
    return 100
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -o %t.d/a.exe --cache-dir %t.d/c1
// RUN: %t.d/a.exe; test $? -eq 1
// RUN: %kairo %s -D__KAIRO_GLOBAL_ALLOCATOR_SET__ -o %t.d/b.exe --cache-dir %t.d/c2
// RUN: %t.d/b.exe; test $? -eq 1
// RUN: %kairo %s -D__KAIRO_GLOBAL_ALLOCATOR_SET -o %t.d/c.exe --cache-dir %t.d/c3
// RUN: %t.d/c.exe; test $? -eq 1
