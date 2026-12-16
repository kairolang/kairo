// In a method of an arena class, a scope opened inside the method serves
// every allocation made while it is open, the object's arena included: a
// field of `self` grown there takes its block from the scope, which frees it
// when it closes while the object keeps it. SC368E whatever allocator the
// scope names, the class's own too (the object does not die in the scope).
// Positives: a hand-written scope with another allocator and with the class's
// own, the block attribute with a call, an element store and a string append.
// Negatives: growth with only the object's arena open, a local of the scope,
// and a const use of a field inside the scope.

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
    pub var text: string

    fn hand_other(self) {
        var s = __builtin_set_scoped_allocator<Other>()
        self.items.push(1)
    }

    fn hand_same(self) {
        var s = __builtin_set_scoped_allocator<Dual>()
        self.items.push(2)
    }

    fn block_other(self) {
        @set_scoped_allocator(Other) {
            self.items.push(3)
            self.items[0] = 4
            self.text.push_str("more")
        }
    }

    fn plain(self) {
        self.items.push(5)
    }

    fn local_and_const(self) -> usize {
        var n: usize = 0
        @set_scoped_allocator(Other) {
            var mine: [i32] = []
            mine.push(6)
            n = self.items.size()
        }
        return n
    }
}

fn main() {}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: alloc_scope_arena_self.k:50:9: error [SC368E]: '[i32]' owns memory, and 'push', which is not 'const', is called on a part of 'self' inside an allocator scope that 'self' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_arena_self.k:48:19: note [SC368N]: 'self' is declared here, outside the allocator scope
// CHECK: alloc_scope_arena_self.k:49:9: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_arena_self.k:55:9: error [SC368E]: '[i32]' owns memory, and 'push', which is not 'const', is called on a part of 'self' inside an allocator scope that 'self' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_arena_self.k:53:18: note [SC368N]: 'self' is declared here, outside the allocator scope
// CHECK: alloc_scope_arena_self.k:54:9: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_arena_self.k:60:13: error [SC368E]: '[i32]' owns memory, and 'push', which is not 'const', is called on a part of 'self' inside an allocator scope that 'self' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_arena_self.k:58:20: note [SC368N]: 'self' is declared here, outside the allocator scope
// CHECK: alloc_scope_arena_self.k:59:9: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_arena_self.k:61:13: error [SC368E]: '[i32]' owns memory, and 'op []=', which is not 'const', writes an element of a part of 'self' inside an allocator scope that 'self' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_arena_self.k:58:20: note [SC368N]: 'self' is declared here, outside the allocator scope
// CHECK: alloc_scope_arena_self.k:59:9: note [SC368N]: the allocator scope opens here
// CHECK: alloc_scope_arena_self.k:62:13: error [SC368E]: 'string' owns memory, and 'push_str', which is not 'const', is called on a part of 'self' inside an allocator scope that 'self' outlives; a block allocated there comes from the scope's allocator, which may reuse its memory once the scope closes
// CHECK: alloc_scope_arena_self.k:58:20: note [SC368N]: 'self' is declared here, outside the allocator scope
// CHECK: alloc_scope_arena_self.k:59:9: note [SC368N]: the allocator scope opens here
