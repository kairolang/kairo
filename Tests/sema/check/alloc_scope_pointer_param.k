// Inside an allocator scope, growing what a pointer parameter points at is
// SC368E: the value was made before the call, so it outlives the scope, and
// an empty container would take its first block from the scope. Positives:
// a method that is not const called through the pointer (the attribute on
// the function, and on a block), an element store through it, and a part of
// the pointee. A by-value parameter grown in the scope stays an error: it is
// dropped after the scope closes. Negatives: a pointer to const, a const
// method through the pointer, the same call with no scope open, and a
// pointer local of the scope that points at a value of the scope.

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

struct Holder {
    pub var items: [i32]
}

@set_scoped_allocator(Arena)
fn g(v: *[i32]) {
    v->push(1)
}

fn in_block(v: *[i32]) {
    @set_scoped_allocator(Arena) {
        v->push(2)
    }
}

@set_scoped_allocator(Arena)
fn store(v: *[i32]) {
    (*v)[0] = 3
}

@set_scoped_allocator(Arena)
fn part(h: *Holder) {
    h->items.push(4)
}

@set_scoped_allocator(Arena)
fn f(v: [i32]) {
    v.push(5)
}

@set_scoped_allocator(Arena)
fn reads(v: *const [i32]) -> usize {
    return v->size()
}

@set_scoped_allocator(Arena)
fn const_call(v: *[i32]) -> usize {
    return v->size()
}

fn no_scope(v: *[i32]) {
    v->push(6)
}

@set_scoped_allocator(Arena)
fn own_value() {
    var mine: [i32] = []
    var *p = &mine
    p->push(7)
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: alloc_scope_pointer_param.k:30:5: error [SC368E]: '[i32]' owns memory, and 'push', which is not 'const', is called on the value the parameter 'v' points at inside an allocator scope that the value the parameter 'v' points at outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_pointer_param.k:29:6: note [SC368N]: the parameter 'v' is declared here; the value it points at was made before the allocator scope opened
// CHECK: alloc_scope_pointer_param.k:28:1: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_pointer_param.k:35:9: error [SC368E]: '[i32]' owns memory, and 'push', which is not 'const', is called on the value the parameter 'v' points at inside an allocator scope that the value the parameter 'v' points at outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_pointer_param.k:33:13: note [SC368N]: the parameter 'v' is declared here; the value it points at was made before the allocator scope opened
// CHECK: alloc_scope_pointer_param.k:34:5: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_pointer_param.k:41:6: error [SC368E]: '[i32]' owns memory, and 'op []=', which is not 'const', writes an element of the value the parameter 'v' points at inside an allocator scope that the value the parameter 'v' points at outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_pointer_param.k:40:10: note [SC368N]: the parameter 'v' is declared here; the value it points at was made before the allocator scope opened
// CHECK: alloc_scope_pointer_param.k:39:1: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_pointer_param.k:46:5: error [SC368E]: '[i32]' owns memory, and 'push', which is not 'const', is called on a part of the value the parameter 'h' points at inside an allocator scope that the value the parameter 'h' points at outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_pointer_param.k:45:9: note [SC368N]: the parameter 'h' is declared here; the value it points at was made before the allocator scope opened
// CHECK: alloc_scope_pointer_param.k:44:1: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_pointer_param.k:51:5: error [SC368E]: '[i32]' owns memory, and 'push', which is not 'const', is called on the parameter 'v' inside an allocator scope that the parameter 'v' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_pointer_param.k:50:6: note [SC368N]: the parameter 'v' is declared here, outside the allocator scope
// CHECK: alloc_scope_pointer_param.k:49:1: note [SC368N]: the allocator scope opens here
