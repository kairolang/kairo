// A vector or map that owns memory, built in an allocator scope and stored
// to a local declared outside it, is SC368E. Values that stay inside the
// scope are accepted.
import builtin::base::alloc::*

static buf: [u8; 4096]
static cur: usize = 0
class Bump {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 { var at = (cur + align - 1) / align * align; cur = at + size; unsafe { return (&buf[0] as unsafe *u8) + at } }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { }
    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return n <= o }
    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 { return realloc_by_copy<Bump>(ptr, o, n, align) }
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return Bump::alloc(size, align) }
    pub static fn enter() -> usize { return cur }
    pub static fn leave(m: usize) { cur = m }
    pub static fn range() -> (unsafe *u8, unsafe *u8) { unsafe { return (&buf[0] as unsafe *u8, (&buf[0] as unsafe *u8) + 4096) } }
}

fn keep_vector() -> usize {
    var outer: [i64]
    @set_scoped_allocator(Bump) {
        var inner: [i64]
        inner.push(1i64)
        outer = inner.copy()
    }
    return outer.size()
}

fn keep_map() -> usize {
    var outer: {i64: i64}
    @set_scoped_allocator(Bump) {
        var inner: {i64: i64}
        inner[1i64] = 2i64
        outer = inner.copy()
    }
    return outer.size()
}

fn keep_string() -> usize {
    var outer = ""
    @set_scoped_allocator(Bump) {
        var inner = "abc".copy()
        outer = inner.copy()
    }
    return outer.size()
}

fn stays_inside() -> usize {
    var n: usize = 0
    @set_scoped_allocator(Bump) {
        var inner: [i64]
        inner.push(1i64)
        n = inner.size()
    }
    return n
}

fn main() -> i32 { return 0 }

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: arena_escape_container_values.k:24:17: error [SC368E]: '[i64]' owns memory, and this value of it is stored to 'outer', which is declared outside the allocator scope
// CHECK: arena_escape_container_values.k:21:5: note [SC368N]: the allocator scope opens here
// CHECK: arena_escape_container_values.k:34:17: error [SC368E]: '{i64: i64}' owns memory, and this value of it is stored to 'outer', which is declared outside the allocator scope
// CHECK: arena_escape_container_values.k:31:5: note [SC368N]: the allocator scope opens here
// CHECK: arena_escape_container_values.k:43:17: error [SC368E]: 'string' owns memory, and this value of it is stored to 'outer', which is declared outside the allocator scope
// CHECK: arena_escape_container_values.k:41:5: note [SC368N]: the allocator scope opens here
