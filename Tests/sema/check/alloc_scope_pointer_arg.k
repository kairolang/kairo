// Inside an allocator scope, a value that outlives the scope handed to a
// callee through a pointer to a value that is not const is SC368E, as an
// `@inout` argument is: the callee may grow it there, and an empty container
// would take its first block from the scope. Positives: a pointer parameter
// passed on, the address of a local declared before the scope, and the
// address of a static. Negatives: the address of a local of the scope, a
// pointer local of the scope that points at one, a callee that takes a
// pointer to const, and the same calls with no scope open.

static buf: [u8; 4096]
static cur: usize = 0
class Arena {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 { var at = cur; cur = at + size; unsafe { return (&buf[0] as unsafe *u8) + at } }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { }
    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return n <= o }
    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 { return Arena::alloc(n, align) }
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return Arena::alloc(size, align) }
    pub static fn enter() -> usize { return cur }
    pub static fn leave(m: usize) { cur = m }
    pub static fn range() -> (unsafe *u8, unsafe *u8) { unsafe { return (&buf[0] as unsafe *u8, (&buf[0] as unsafe *u8) + 4096) } }
}

static seen: [i32]

fn fill(v: *[i32], n: i32) {
    for var i = 0; i < n; i += 1 { v->push(i) }
}

fn total(v: *const [i32]) -> usize {
    return v->size()
}

@set_scoped_allocator(Arena)
fn grow_in_b(v: *[i32]) {
    fill(v, 10)
}

fn outer_local() {
    var outer: [i32] = []
    @set_scoped_allocator(Arena) {
        fill(&outer, 10)
    }
}

@set_scoped_allocator(Arena)
fn to_static() {
    fill(&seen, 10)
}

@set_scoped_allocator(Arena)
fn inner_ok(v: *[i32]) -> usize {
    var mine: [i32] = []
    fill(&mine, 10)
    var *p = &mine
    fill(p, 10)
    return total(v)
}

fn no_scope(v: *[i32]) {
    var outer: [i32] = []
    fill(&outer, 10)
    fill(v, 10)
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: alloc_scope_pointer_arg.k:35:10: error [SC368E]: '[i32]' owns memory, and the parameter 'v' of 'fill', a pointer to a value that is not 'const', is given a pointer to the value the parameter 'v' points at inside an allocator scope that the value the parameter 'v' points at outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_pointer_arg.k:34:14: note [SC368N]: the parameter 'v' is declared here; the value it points at was made before the allocator scope opened
// CHECK: alloc_scope_pointer_arg.k:33:1: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_pointer_arg.k:41:14: error [SC368E]: '[i32]' owns memory, and the parameter 'v' of 'fill', a pointer to a value that is not 'const', is given a pointer to 'outer' inside an allocator scope that 'outer' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_pointer_arg.k:39:5: note [SC368N]: 'outer' is declared here, outside the allocator scope
// CHECK: alloc_scope_pointer_arg.k:40:5: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_pointer_arg.k:47:10: error [SC368E]: '[i32]' owns memory, and the parameter 'v' of 'fill', a pointer to a value that is not 'const', is given a pointer to the static variable 'seen' inside an allocator scope that the static variable 'seen' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_pointer_arg.k:23:1: note [SC368N]: the static variable 'seen' is declared here, outside the allocator scope
// CHECK: alloc_scope_pointer_arg.k:45:1: note [SC368N]: the allocator scope opens here
