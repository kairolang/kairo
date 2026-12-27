// A value declared before an allocator scope and handed in it, beside a pack
// expansion, to a parameter the callee may grow it through is SC368E as it is
// in a call with no expansion: an `@inout` parameter, or a pointer to a value
// that is not `const`. Every argument a pack takes is asked

static buf: [u8; 4096]
static at:  usize      = 0

class Bump {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        var p = (at + align - 1) / align * align
        at = p + size
        unsafe {
            return (&buf[0] as unsafe *u8) + p
        }
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { }

    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool {
        return n <= o
    }

    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        return Bump::alloc(n, align)
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        return Bump::alloc(size, align)
    }

    pub static fn enter() -> usize {
        return at
    }

    pub static fn leave(m: usize) {
        at = m
    }

    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        unsafe {
            return (&buf[0] as unsafe *u8, (&buf[0] as unsafe *u8) + 4096)
        }
    }
}

fn fill(n: i32, v: *[i32]) {
    v->push(n)
}

fn grow(n: i32, @inout v: [i32]) {
    v.push(n)
}

fn fill_all(n: i32, ...vs: *[i32]) {
    for v in vs {
        v->push(n)
    }
}

fn size(n: i32, const v: [i32]) -> usize {
    return v.size()
}

fn <...X> by_pointer(...xs: X) {
    var outer: [i32] = []
    @allocator(Bump)
    {
        fill(xs..., &outer)
    }
}

fn <...X> by_inout(...xs: X) {
    var outer: [i32] = []
    @allocator(Bump)
    {
        grow(xs..., outer)
    }
}

fn to_pack() {
    var outer:  [i32] = []
    var second: [i32] = []
    @allocator(Bump)
    {
        fill_all(3, &outer, &second)
    }
}

fn <...X> only_read(...xs: X) -> usize {
    var outer: [i32] = []
    @allocator(Bump)
    {
        return size(xs..., outer)
    }
}

fn <...X> inside(...xs: X) {
    @allocator(Bump)
    {
        var inner: [i32] = []
        fill(xs..., &inner)
    }
}

fn main() -> i32 {
    by_pointer(3)
    by_inout(3)
    to_pack()
    inside(3)
    return only_read(3) as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK-DAG: arena_escape_beside_pack.k:69:{{[0-9]+}}: error [SC368E]
// CHECK-DAG: arena_escape_beside_pack.k:77:{{[0-9]+}}: error [SC368E]
// CHECK-DAG: arena_escape_beside_pack.k:86:21: error [SC368E]
// CHECK-DAG: arena_escape_beside_pack.k:86:29: error [SC368E]
