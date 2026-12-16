// SC368E through the shapes the field and scope rules reach indirectly: an
// element of an arena field written through an operator that is not const
// (a map inserts the key, `=` and `+=` alike; a vector element store is
// rejected the same way), and a pointer local, which stands for what its
// initializer points at: a field of an arena object reached through one,
// and a store from a scope through one that points at an outer local or
// comes from a parameter. A pointer local to a field of `self` in the
// object's own method, and one to a local of the scope, are accepted, and
// so are element reads from outside.
import builtin::base::alloc::*
import inputs::counting_arenas::*

static buf: [u8; 65536]
static at:  usize = 0
class Bump {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 { var p = (at + align - 1) / align * align; at = p + size; unsafe { return (&buf[0] as unsafe *u8) + p } }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { }
    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return n <= o }
    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 { return realloc_by_copy<Bump>(ptr, o, n, align) }
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return Bump::alloc(size, align) }
    pub static fn enter() -> usize { return at }
    pub static fn leave(m: usize) { at = m }
    pub static fn range() -> (unsafe *u8, unsafe *u8) { unsafe { return (&buf[0] as unsafe *u8, (&buf[0] as unsafe *u8) + 65536) } }
}

@set_scoped_allocator(Arenas)
class Log {
    pub var m:     {string: i32}
    pub var items: [i32]
    pub var text:  string

    fn own_alias(self) {
        var *p = &self.items
        p->push(1)
        var *t = &self.text
        *t = "kept by the object .................................".copy()
    }
}

fn map_insert(l: *Log) {
    l->m["k"] = 1
    l->m["k"] += 1
}

fn vector_store(l: *Log) {
    l->items[0] = 5
}

fn field_alias(l: *Log) {
    var *p = &l->items
    p->push(3)
    var *t = &l->text
    *t = "replaced through a pointer"
}

fn reads(l: *const Log) -> i32 {
    return l->items[0] + l->m["k"]
}

fn outer_alias() -> usize {
    var outer = ""
    @set_scoped_allocator(Bump) {
        var *p = &outer
        *p = "through a pointer to an outer local ..................".copy()
    }
    return outer.size()
}

@set_scoped_allocator(Bump)
fn param_alias(out: *string) {
    var *p = out
    *p = "through a pointer copied from a parameter ............".copy()
}

@set_scoped_allocator(Bump)
fn inner_alias() -> usize {
    var s = ""
    var *p = &s
    *p = "a local of the scope, through a pointer ..............".copy()
    return s.size()
}

// A move out of a part of an owning arena field takes its blocks out too.
struct Pair {
    pub var a: string
    pub var n: i32
}

@set_scoped_allocator(Arenas)
class Holder {
    pub var p: Pair
    pub var t: (string, i32)
}

fn part_moves() -> usize {
    var h = Holder()
    var x = h.p.a
    var y = h.t.0
    var n = h.p.n
    return x.size() + y.size() + n as usize
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: arena_escape_alias_errors.k:41:5: error [SC368E]: the field 'm' of 'Log' holds memory from the object's arena, which is open only in the methods of 'Log': here it is changed by 'op []=', which is not 'const'
// CHECK: arena_escape_alias_errors.k:26:1: note [SC368N]: each 'Log' allocates in an arena of its own from here
// CHECK: arena_escape_alias_errors.k:42:5: error [SC368E]: the field 'm' of 'Log' holds memory from the object's arena, which is open only in the methods of 'Log': here it is changed by 'op []=', which is not 'const'
// CHECK: arena_escape_alias_errors.k:26:1: note [SC368N]: each 'Log' allocates in an arena of its own from here
// CHECK: arena_escape_alias_errors.k:46:5: error [SC368E]: the field 'items' of 'Log' holds memory from the object's arena, which is open only in the methods of 'Log': here it is changed by 'op []=', which is not 'const'
// CHECK: arena_escape_alias_errors.k:26:1: note [SC368N]: each 'Log' allocates in an arena of its own from here
// CHECK: arena_escape_alias_errors.k:51:5: error [SC368E]: the field 'items' of 'Log' holds memory from the object's arena, which is open only in the methods of 'Log': here it is changed by 'push', which is not 'const'
// CHECK: arena_escape_alias_errors.k:26:1: note [SC368N]: each 'Log' allocates in an arena of its own from here
// CHECK: arena_escape_alias_errors.k:53:6: error [SC368E]: the field 'text' of 'Log' holds memory from the object's arena, which is open only in the methods of 'Log': here it is assigned to
// CHECK: arena_escape_alias_errors.k:26:1: note [SC368N]: each 'Log' allocates in an arena of its own from here
// CHECK: arena_escape_alias_errors.k:64:14: error [SC368E]: 'string' owns memory, and this value of it is stored to 'outer', which is declared outside the allocator scope; its memory comes from the scope's allocator, which may reuse it once the scope closes
// CHECK: arena_escape_alias_errors.k:62:5: note [SC368N]: the allocator scope opens here
// CHECK: arena_escape_alias_errors.k:72:10: error [SC368E]: 'string' owns memory, and this value of it is stored through the parameter 'out', which outlives the allocator scope; its memory comes from the scope's allocator, which may reuse it once the scope closes
// CHECK: arena_escape_alias_errors.k:69:1: note [SC368N]: the allocator scope opens here
// CHECK: arena_escape_alias_errors.k:97:13: error [SC368E]: the field 'p' of 'Holder' holds memory from the object's arena, which is open only in the methods of 'Holder': here a part of it is moved out
// CHECK: fix-it:"{{.*}}arena_escape_alias_errors.k":{97:18-97:18}:".copy()"
// CHECK: arena_escape_alias_errors.k:89:1: note [SC368N]: each 'Holder' allocates in an arena of its own from here
// CHECK: arena_escape_alias_errors.k:98:13: error [SC368E]: the field 't' of 'Holder' holds memory from the object's arena, which is open only in the methods of 'Holder': here a part of it is moved out
// CHECK: fix-it:"{{.*}}arena_escape_alias_errors.k":{98:18-98:18}:".copy()"
// CHECK: arena_escape_alias_errors.k:89:1: note [SC368N]: each 'Holder' allocates in an arena of its own from here
