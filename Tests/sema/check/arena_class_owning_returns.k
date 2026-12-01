// An arena class's method that returns a value owning memory by value is
// SC368E, `to_string` included: the value is built in the object's arena,
// which nothing outside the object can grow or free. From outside the
// class's methods, a vector element store through the field is rejected
// together with a map insert: both go through an `op []=` that is not
// const, and the check does not tell a growing one from one that is not.

static buf: [u8; 4096]

class Arenas {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 { unsafe { return &buf[0] as unsafe *u8 } }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { }
    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return n <= o }
    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 { return Arenas::alloc(n, align) }
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return Arenas::alloc(size, align) }
    pub static fn arena_open() -> usize { return 1 }
    pub static fn arena_close(arena: usize) { }
    pub static fn arena_enter(arena: usize) -> usize { return 0 }
    pub static fn arena_leave(previous: usize) { }
    pub static fn arena_range(arena: usize) -> (unsafe *u8, unsafe *u8) { unsafe { return (&buf[0] as unsafe *u8, (&buf[0] as unsafe *u8) + 4096) } }
}

@set_scoped_allocator(Arenas)
class Doc {
    pub var title: string
    pub var items: [i32]
    pub var index: {string: i32}

    fn to_string(const self) -> string {
        return self.title.copy()
    }

    fn view(const self) -> *const string {
        return &self.title
    }
}

fn writes(d: *Doc) {
    d->items[0] = 5
    d->index["k"] = 1
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: arena_class_owning_returns.k:30:16: error [SC368E]: 'string' owns memory, and this value of it is returned from the method; a method of 'Doc' allocates it in the object's arena, which nothing outside the object can grow or free
// CHECK: arena_class_owning_returns.k:23:1: note [SC368N]: each 'Doc' allocates in an arena of its own from here
// CHECK: arena_class_owning_returns.k:39:5: error [SC368E]: the field 'items' of 'Doc' holds memory from the object's arena, which is open only in the methods of 'Doc': here it is changed by 'op []=', which is not 'const'
// CHECK: arena_class_owning_returns.k:23:1: note [SC368N]: each 'Doc' allocates in an arena of its own from here
// CHECK: arena_class_owning_returns.k:40:5: error [SC368E]: the field 'index' of 'Doc' holds memory from the object's arena, which is open only in the methods of 'Doc': here it is changed by 'op []=', which is not 'const'
// CHECK: arena_class_owning_returns.k:23:1: note [SC368N]: each 'Doc' allocates in an arena of its own from here
