// Inside an allocator scope, a change to a value that owns memory and
// outlives the scope is SC368E: an empty container takes its first block
// from the scope in effect, and may lose it when the scope closes. Notes at
// the value's declaration and at the scope. Positives: an outer vector
// grown, a string appended to, an element store and a compound assignment
// through operators that are not const, an `@inout` argument, a by-value
// parameter and `self` grown in a scoped function, a static, a local of an
// outer scope grown in an inner one, a part of an outer struct, a pointer
// local to an outer vector, and a closure written inside the scope that
// holds an outer vector by pointer. Then the field rule where the scope's
// allocator is not the class's, or the object outlives the scope.

import builtin::base::alloc::*

static buf: [u8; 4096]
static cur: usize = 0

class Dual {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 { var at = (cur + align - 1) / align * align; cur = at + size; unsafe { return (&buf[0] as unsafe *u8) + at } }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { }
    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return n <= o }
    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 { return Dual::alloc(n, align) }
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return Dual::alloc(size, align) }
    pub static fn enter() -> usize { return cur }
    pub static fn leave(m: usize) { cur = m }
    pub static fn range() -> (unsafe *u8, unsafe *u8) { unsafe { return (&buf[0] as unsafe *u8, (&buf[0] as unsafe *u8) + 4096) } }
    pub static fn arena_open() -> usize { return 1 }
    pub static fn arena_close(arena: usize) { }
    pub static fn arena_enter(arena: usize) -> usize { return 0 }
    pub static fn arena_leave(previous: usize) { }
    pub static fn arena_range(arena: usize) -> (unsafe *u8, unsafe *u8) { unsafe { return (&buf[0] as unsafe *u8, (&buf[0] as unsafe *u8) + 4096) } }
}

class Other {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 { return Dual::alloc(size, align) }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { }
    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return n <= o }
    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 { return Dual::alloc(n, align) }
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return Dual::alloc(size, align) }
    pub static fn enter() -> usize { return cur }
    pub static fn leave(m: usize) { cur = m }
    pub static fn range() -> (unsafe *u8, unsafe *u8) { unsafe { return (&buf[0] as unsafe *u8, (&buf[0] as unsafe *u8) + 4096) } }
}

@set_scoped_allocator(Dual)
class Log {
    pub var items: [i32]
}

struct Holder {
    pub var items: [i32]
}

class Keeper {
    pub var items: [i32]

    @set_scoped_allocator(Dual)
    fn fill(self) {
        self.items.push(1)
    }
}

static seen: [i32]

fn add_one(@inout v: [i32]) {
    v.push(1)
}

fn first_growth() -> i32 {
    var v: [i32] = []
    @set_scoped_allocator(Dual) {
        v.push(1)
    }
    return v[0]
}

fn shapes() {
    var v: [i32] = [1]
    var t = "abc".copy()
    var h = Holder()
    @set_scoped_allocator(Dual) {
        t.push_str("def")
        v[0] = 5
        t += "ghi"
        add_one(&v)
        seen.push(2)
        h.items.push(3)
        var *p = &v
        p->push(4)
    }
}

@set_scoped_allocator(Dual)
fn nested() {
    var mid: [i32] = []
    @set_scoped_allocator(Other) {
        mid.push(1)
    }
}

@set_scoped_allocator(Dual)
fn by_value(v: [i32]) -> usize {
    v.push(1)
    return v.size()
}

fn in_closure() {
    var v: [i32] = []
    @set_scoped_allocator(Dual) {
        var f = fn ()|*v| { v->push(1) }
        f()
    }
}

@set_scoped_allocator(Other)
fn fold_mismatch() {
    var l = Log()
    l.items.push(1)
}

fn fold_outlives() {
    var l = Log()
    @set_scoped_allocator(Dual) {
        l.items.push(1)
    }
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: alloc_scope_outer_errors.k:59:9: error [SC368E]: '[i32]' owns memory, and 'push', which is not 'const', is called on a part of 'self' inside an allocator scope that 'self' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_outer_errors.k:58:13: note [SC368N]: 'self' is declared here, outside the allocator scope
// CHECK: alloc_scope_outer_errors.k:57:5: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_outer_errors.k:72:9: error [SC368E]: '[i32]' owns memory, and 'push', which is not 'const', is called on 'v' inside an allocator scope that 'v' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_outer_errors.k:70:5: note [SC368N]: 'v' is declared here, outside the allocator scope
// CHECK: alloc_scope_outer_errors.k:71:5: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_outer_errors.k:82:9: error [SC368E]: 'string' owns memory, and 'push_str', which is not 'const', is called on 't' inside an allocator scope that 't' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_outer_errors.k:79:5: note [SC368N]: 't' is declared here, outside the allocator scope
// CHECK: alloc_scope_outer_errors.k:81:5: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_outer_errors.k:83:9: error [SC368E]: '[i32]' owns memory, and 'op []=', which is not 'const', writes an element of 'v' inside an allocator scope that 'v' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_outer_errors.k:78:5: note [SC368N]: 'v' is declared here, outside the allocator scope
// CHECK: alloc_scope_outer_errors.k:81:5: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_outer_errors.k:84:9: error [SC368E]: 'string' owns memory, and 'op +=', which is not 'const', is applied to 't' inside an allocator scope that 't' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_outer_errors.k:79:5: note [SC368N]: 't' is declared here, outside the allocator scope
// CHECK: alloc_scope_outer_errors.k:81:5: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_outer_errors.k:85:17: error [SC368E]: '[i32]' owns memory, and the '@inout' parameter 'v' of 'add_one' is given 'v' inside an allocator scope that 'v' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_outer_errors.k:78:5: note [SC368N]: 'v' is declared here, outside the allocator scope
// CHECK: alloc_scope_outer_errors.k:81:5: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_outer_errors.k:86:9: error [SC368E]: '[i32]' owns memory, and 'push', which is not 'const', is called on the static variable 'seen' inside an allocator scope that the static variable 'seen' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_outer_errors.k:63:1: note [SC368N]: the static variable 'seen' is declared here, outside the allocator scope
// CHECK: alloc_scope_outer_errors.k:81:5: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_outer_errors.k:87:9: error [SC368E]: '[i32]' owns memory, and 'push', which is not 'const', is called on a part of 'h' inside an allocator scope that 'h' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_outer_errors.k:80:5: note [SC368N]: 'h' is declared here, outside the allocator scope
// CHECK: alloc_scope_outer_errors.k:81:5: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_outer_errors.k:89:9: error [SC368E]: '[i32]' owns memory, and 'push', which is not 'const', is called on 'v' inside an allocator scope that 'v' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_outer_errors.k:78:5: note [SC368N]: 'v' is declared here, outside the allocator scope
// CHECK: alloc_scope_outer_errors.k:81:5: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_outer_errors.k:97:9: error [SC368E]: '[i32]' owns memory, and 'push', which is not 'const', is called on 'mid' inside an allocator scope that 'mid' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_outer_errors.k:95:5: note [SC368N]: 'mid' is declared here, outside the allocator scope
// CHECK: alloc_scope_outer_errors.k:96:5: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_outer_errors.k:103:5: error [SC368E]: '[i32]' owns memory, and 'push', which is not 'const', is called on the parameter 'v' inside an allocator scope that the parameter 'v' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_outer_errors.k:102:13: note [SC368N]: the parameter 'v' is declared here, outside the allocator scope
// CHECK: alloc_scope_outer_errors.k:101:1: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_outer_errors.k:110:29: error [SC368E]: '[i32]' owns memory, and 'push', which is not 'const', is called on 'v' inside an allocator scope that 'v' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_outer_errors.k:108:5: note [SC368N]: 'v' is declared here, outside the allocator scope
// CHECK: alloc_scope_outer_errors.k:109:5: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_outer_errors.k:118:5: error [SC368E]: the field 'items' of 'Log' holds memory from the object's arena, which is open only in the methods of 'Log': here it is changed by 'push', which is not 'const'
// CHECK: alloc_scope_outer_errors.k:45:1: note [SC368N]: each 'Log' allocates in an arena of its own from here
// CHECK: alloc_scope_outer_errors.k:124:9: error [SC368E]: the field 'items' of 'Log' holds memory from the object's arena, which is open only in the methods of 'Log': here it is changed by 'push', which is not 'const'
// CHECK: alloc_scope_outer_errors.k:45:1: note [SC368N]: each 'Log' allocates in an arena of its own from here
