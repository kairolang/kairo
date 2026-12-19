// A by-value parameter changed in an allocator scope is SC368E when the
// scope does not close with the function's body, or when what changes is not
// the parameter's own: the block could be overwritten while something still
// reads it. Positives: the scope of a block, the inner of two scopes, a
// guard with a local declared before it, an element of a slice, what a
// pointer field points at, an `@move` and an `@inout` parameter, an `async`
// function, and the parameter returned or stored to a static. Negatives
// (`fine`): the parameter, a part, an element and an assignment in the scope
// of the function, a const read in a block's scope, and a closure that holds
// the parameter by pointer.

static buf: [u8; 4096]
static cur: usize      = 0
class Arena {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        var at = cur
        cur = at + size
        unsafe {
            return (&buf[0] as unsafe *u8) + at
        }
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { }
    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool {
        return n <= o
    }

    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        return Arena::alloc(n, align)
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        return Arena::alloc(size, align)
    }

    pub static fn enter() -> usize {
        return cur
    }

    pub static fn leave(m: usize) {
        cur = m
    }

    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        unsafe {
            return (&buf[0] as unsafe *u8, (&buf[0] as unsafe *u8) + 4096)
        }
    }
}

struct Bag {
    pub var items: [i32]
}

struct Ref {
    pub var to: *[i32]
}

static kept: [i32]

fn in_block(v: [i32]) -> i32 {
    @allocator(Arena)
    {
        v.push(1)
    }

    return v[0]
}

@allocator(Arena)
fn inner(v: [i32]) -> i32 {
    @allocator(Arena)
    {
        v.push(2)
    }

    return v[0]
}

fn after_a_local(v: [i32]) {
    var n = 0
    var s = __builtin_set_scoped_allocator<Arena>()
    v.push(3)
}

@allocator(Arena)
fn of_slice(s: [[i32];]) {
    s[0].push(4)
}

@allocator(Arena)
fn of_pointer(r: Ref) {
    r.to->push(5)
}

@allocator(Arena)
fn by_move(@move v: [i32]) {
    v.push(6)
}

@allocator(Arena)
fn by_inout(@inout v: [i32]) {
    v.push(7)
}

@allocator(Arena)
fn later(v: [i32]) async -> i32 {
    v.push(8)
    return v[0]
}

@allocator(Arena)
fn returned(v: [i32]) -> [i32] {
    v.push(9)
    return v
}

@allocator(Arena)
fn stored(v: [i32]) {
    v.push(10)
    kept = v
}

fn assigned(v: [i32]) -> i32 {
    @allocator(Arena)
    {
        var w: [i32] = [11]
        v = w
    }

    return v[0]
}

@allocator(Arena)
fn fine(v: [i32], b: Bag, e: [[i32]], w: [i32], c: [i32]) -> i32 {
    v.push(1)
    b.items.push(2)
    e[0].push(3)
    var made: [i32] = [4]
    w       = made
    b.items = [5]
    var grow = fn ()|*c| { c->push(6) }
    grow()
    return v[0] + b.items[0] + w[0] + c[0]
}

fn fine_read(v: [i32]) -> usize {
    var n = 0usize
    @allocator(Arena)
    {
        n = v.size()
    }

    return n
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: alloc_scope_by_value_errors.k:64:9: error [SC368E]: '[i32]' owns memory, and 'push', which is not 'const', is called on the parameter 'v' inside an allocator scope that the parameter 'v' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_by_value_errors.k:61:13: note [SC368N]: the parameter 'v' is declared here, outside the allocator scope
// CHECK: alloc_scope_by_value_errors.k:62:5: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_by_value_errors.k:74:9: error [SC368E]: '[i32]' owns memory, and 'push', which is not 'const', is called on the parameter 'v' inside an allocator scope that the parameter 'v' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_by_value_errors.k:71:10: note [SC368N]: the parameter 'v' is declared here, outside the allocator scope
// CHECK: alloc_scope_by_value_errors.k:72:5: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_by_value_errors.k:83:5: error [SC368E]: '[i32]' owns memory, and 'push', which is not 'const', is called on the parameter 'v' inside an allocator scope that the parameter 'v' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_by_value_errors.k:80:18: note [SC368N]: the parameter 'v' is declared here, outside the allocator scope
// CHECK: alloc_scope_by_value_errors.k:82:5: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_by_value_errors.k:88:5: error [SC368E]: '[i32]' owns memory, and 'push', which is not 'const', is called on a part of the parameter 's' inside an allocator scope that the parameter 's' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_by_value_errors.k:87:13: note [SC368N]: the parameter 's' is declared here, outside the allocator scope
// CHECK: alloc_scope_by_value_errors.k:86:1: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_by_value_errors.k:93:5: error [SC368E]: '[i32]' owns memory, and 'push', which is not 'const', is called on a part of the parameter 'r' inside an allocator scope that the parameter 'r' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_by_value_errors.k:92:15: note [SC368N]: the parameter 'r' is declared here, outside the allocator scope
// CHECK: alloc_scope_by_value_errors.k:91:1: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_by_value_errors.k:98:5: error [SC368E]: '[i32]' owns memory, and 'push', which is not 'const', is called on the parameter 'v' inside an allocator scope that the parameter 'v' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_by_value_errors.k:97:18: note [SC368N]: the parameter 'v' is declared here, outside the allocator scope
// CHECK: alloc_scope_by_value_errors.k:96:1: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_by_value_errors.k:103:5: error [SC368E]: '[i32]' owns memory, and 'push', which is not 'const', is called on the parameter 'v' inside an allocator scope that the parameter 'v' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_by_value_errors.k:102:20: note [SC368N]: the parameter 'v' is declared here, outside the allocator scope
// CHECK: alloc_scope_by_value_errors.k:101:1: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_by_value_errors.k:108:5: error [SC368E]: '[i32]' owns memory, and 'push', which is not 'const', is called on the parameter 'v' inside an allocator scope that the parameter 'v' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_by_value_errors.k:107:10: note [SC368N]: the parameter 'v' is declared here, outside the allocator scope
// CHECK: alloc_scope_by_value_errors.k:106:1: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_by_value_errors.k:115:12: error [SC368E]: '[i32]' owns memory, and this value of it is returned from the allocator scope; its memory comes from the scope's allocator, which may reuse it once the scope closes
// CHECK: alloc_scope_by_value_errors.k:112:1: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_by_value_errors.k:121:12: error [SC368E]: '[i32]' owns memory, and this value of it is stored to the static variable 'kept'; its memory comes from the scope's allocator, which may reuse it once the scope closes
// CHECK: alloc_scope_by_value_errors.k:118:1: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_by_value_errors.k:128:13: error [SC368E]: '[i32]' owns memory, and this value of it is stored to the parameter 'v', which outlives the allocator scope; its memory comes from the scope's allocator, which may reuse it once the scope closes
// CHECK: alloc_scope_by_value_errors.k:125:5: note [SC368N]: the allocator scope opens here
