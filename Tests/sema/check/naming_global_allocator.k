// `@set_global_allocator(A)` makes a type alias the user never writes, so the
// naming convention has nothing to say about it. A name the user does write
// beside it is still checked.
// RUN: { %kairo %s --type-check-only -W SC388 2>&1 || true; } | %FileCheck %s --implicit-check-not=SC388W

class Arena {
    static fn alloc(size: usize, align: usize) -> unsafe *u8 { return &null }
    static fn free(ptr: unsafe *u8, size: usize, align: usize) { }
    static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return false }
    static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 { return &null }
    static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return &null }
}

@set_global_allocator(Arena)

class bad_name { }
// CHECK: naming_global_allocator.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: {{.*}}'bad_name'

fn main() -> i32 {
    return 0
}
