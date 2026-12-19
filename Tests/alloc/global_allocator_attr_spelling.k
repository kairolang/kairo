// `@global_allocator(A)` on a line of its own at file scope makes A the
// program's Global: `@create` reaches Counting (exit 1), and the file builds
// whole with no flag.
import builtin::base::alloc::*
static n: i32 = 0
class Counting {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 { n += 1; return System::alloc(size, align) }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { System::free(ptr, size, align) }
    static fn resize(ptr: unsafe *u8, o: usize, nn: usize, align: usize) -> bool { return nn <= o }
    static fn realloc(ptr: unsafe *u8, o: usize, nn: usize, align: usize) -> unsafe *u8 { return realloc_by_copy<Counting>(ptr, o, nn, align) }
    static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return System::alloc_zeroed(size, align) }
}
@global_allocator(Counting)
fn main() -> i32 {
    var *p = @create i64(1i64)
    @destroy p
    return n
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -o %t.d/a.exe
// RUN: %t.d/a.exe; test $? -eq 1
