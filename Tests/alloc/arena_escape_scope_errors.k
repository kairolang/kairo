// A value that owns memory leaving the allocator scope it was allocated in
// is SC368E, with a note where the scope opens: from a function or block
// with `@set_scoped_allocator` and after a hand-written __builtin_set_scoped_allocator.
// A return (of a by-value parameter too: the rule goes by type), a panic,
// a store to a static, through a parameter, to a local declared before the
// scope opened (in an outer block, or earlier in the same block), and a
// static local's initializer. Nullable, tuple, vector and enum-payload
// types that hold a string own memory too, and so does an f-string; a plain
// string literal is read-only data and is not reported.
import builtin::base::alloc::*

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

class Oops {
    pub var why: string
    fn Oops(self, const w: string) { self.why = w.copy() }
    fn op panic (const self) -> string { return "oops" }
}

enum Shape { Named { s: string }, Empty }

static kept: string = ""

@set_scoped_allocator(Bump)
fn ret_local() -> string {
    var s = "built in the scope ................................".copy()
    return s
}

@set_scoped_allocator(Bump)
fn ret_param(s: string) -> string {
    return s
}

@set_scoped_allocator(Bump)
fn raise(k: i32) panic -> i32 {
    if k > 0 {
        panic Oops("in the scope")
    }
    return 0
}

@set_scoped_allocator(Bump)
fn to_static() {
    var s = "to a static ......................................".copy()
    kept = s
}

@set_scoped_allocator(Bump)
fn through_param(out: *string) {
    var s = "through a parameter ...............................".copy()
    *out = s
}

@set_scoped_allocator(Bump)
fn static_local() -> usize {
    var s = "a static local's initializer ......................".copy()
    static once: string = s
    return once.size()
}

fn outer_local() -> usize {
    var outer = ""
    @set_scoped_allocator(Bump) {
        var s = "to an outer local ..................................".copy()
        outer = s
    }
    return outer.size()
}

@set_scoped_allocator(Bump)
fn inner_block() -> usize {
    var outer = ""
    @set_scoped_allocator(Bump) {
        var s = "an inner scope's value in the outer scope's local ..".copy()
        outer = s
    }
    return outer.size()
}

fn hand_written() -> string {
    var early = ""
    var g = __builtin_set_scoped_allocator<Bump>()
    var s = "after a hand-written scope ........................".copy()
    early = s.copy()
    return s
}

@set_scoped_allocator(Bump)
fn ret_nullable() -> string? {
    var s = "a nullable ........................................".copy()
    return s
}

@set_scoped_allocator(Bump)
fn ret_tuple() -> (string, i32) {
    var t = ("a tuple ...........................................".copy(), 1)
    return t
}

@set_scoped_allocator(Bump)
fn ret_vector() -> [string] {
    var v: [string] = []
    v.push("a vector ..........................................".copy())
    return v
}

@set_scoped_allocator(Bump)
fn ret_enum() -> Shape {
    var e = Shape::Named { s: "an enum payload ...................................".copy() }
    return e
}

@set_scoped_allocator(Bump)
fn ret_fstring(n: i32) -> string {
    return f"{n} items, formatted in the scope"
}

@set_scoped_allocator(Bump)
fn fstring_to_static(n: i32) {
    kept = f"{n}"
}

@set_scoped_allocator(Bump)
fn ret_literal() -> string {
    return "a plain literal is not allocated"
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: arena_escape_scope_errors.k:38:12: error [SC368E]: 'string' owns memory, and this value of it is returned from the allocator scope; its memory comes from the scope's allocator, which may reuse it once the scope closes
// CHECK: arena_escape_scope_errors.k:35:1: note [SC368N]: the allocator scope opens here
// CHECK: arena_escape_scope_errors.k:43:12: error [SC368E]: 'string' owns memory, and this value of it is returned from the allocator scope; its memory comes from the scope's allocator, which may reuse it once the scope closes
// CHECK: arena_escape_scope_errors.k:41:1: note [SC368N]: the allocator scope opens here
// CHECK: arena_escape_scope_errors.k:49:15: error [SC368E]: 'Oops' owns memory, and this value of it is raised out of the allocator scope; its memory comes from the scope's allocator, which may reuse it once the scope closes
// CHECK: arena_escape_scope_errors.k:46:1: note [SC368N]: the allocator scope opens here
// CHECK: arena_escape_scope_errors.k:57:12: error [SC368E]: 'string' owns memory, and this value of it is stored to the static variable 'kept'; its memory comes from the scope's allocator, which may reuse it once the scope closes
// CHECK: arena_escape_scope_errors.k:54:1: note [SC368N]: the allocator scope opens here
// CHECK: arena_escape_scope_errors.k:63:12: error [SC368E]: 'string' owns memory, and this value of it is stored through the parameter 'out', which outlives the allocator scope; its memory comes from the scope's allocator, which may reuse it once the scope closes
// CHECK: arena_escape_scope_errors.k:60:1: note [SC368N]: the allocator scope opens here
// CHECK: arena_escape_scope_errors.k:69:27: error [SC368E]: 'string' owns memory, and this value of it initializes the static variable 'once'; its memory comes from the scope's allocator, which may reuse it once the scope closes
// CHECK: arena_escape_scope_errors.k:66:1: note [SC368N]: the allocator scope opens here
// CHECK: arena_escape_scope_errors.k:77:17: error [SC368E]: 'string' owns memory, and this value of it is stored to 'outer', which is declared outside the allocator scope; its memory comes from the scope's allocator, which may reuse it once the scope closes
// CHECK: arena_escape_scope_errors.k:75:5: note [SC368N]: the allocator scope opens here
// CHECK: arena_escape_scope_errors.k:87:17: error [SC368E]: 'string' owns memory, and this value of it is stored to 'outer', which is declared outside the allocator scope; its memory comes from the scope's allocator, which may reuse it once the scope closes
// CHECK: arena_escape_scope_errors.k:85:5: note [SC368N]: the allocator scope opens here
// CHECK: arena_escape_scope_errors.k:96:13: error [SC368E]: 'string' owns memory, and this value of it is stored to 'early', which is declared outside the allocator scope; its memory comes from the scope's allocator, which may reuse it once the scope closes
// CHECK: arena_escape_scope_errors.k:94:5: note [SC368N]: the allocator scope opens here
// CHECK: arena_escape_scope_errors.k:97:12: error [SC368E]: 'string' owns memory, and this value of it is returned from the allocator scope; its memory comes from the scope's allocator, which may reuse it once the scope closes
// CHECK: arena_escape_scope_errors.k:94:5: note [SC368N]: the allocator scope opens here
// CHECK: arena_escape_scope_errors.k:103:12: error [SC368E]: 'string' owns memory, and this value of it is returned from the allocator scope; its memory comes from the scope's allocator, which may reuse it once the scope closes
// CHECK: arena_escape_scope_errors.k:100:1: note [SC368N]: the allocator scope opens here
// CHECK: arena_escape_scope_errors.k:109:12: error [SC368E]: '(string, i32)' owns memory, and this value of it is returned from the allocator scope; its memory comes from the scope's allocator, which may reuse it once the scope closes
// CHECK: arena_escape_scope_errors.k:106:1: note [SC368N]: the allocator scope opens here
// CHECK: arena_escape_scope_errors.k:116:12: error [SC368E]: '[string]' owns memory, and this value of it is returned from the allocator scope; its memory comes from the scope's allocator, which may reuse it once the scope closes
// CHECK: arena_escape_scope_errors.k:112:1: note [SC368N]: the allocator scope opens here
// CHECK: arena_escape_scope_errors.k:122:12: error [SC368E]: 'Shape' owns memory, and this value of it is returned from the allocator scope; its memory comes from the scope's allocator, which may reuse it once the scope closes
// CHECK: arena_escape_scope_errors.k:119:1: note [SC368N]: the allocator scope opens here
// CHECK: arena_escape_scope_errors.k:127:13: error [SC368E]: 'string' owns memory, and this value of it is returned from the allocator scope; its memory comes from the scope's allocator, which may reuse it once the scope closes
// CHECK: arena_escape_scope_errors.k:125:1: note [SC368N]: the allocator scope opens here
// CHECK: arena_escape_scope_errors.k:132:13: error [SC368E]: 'string' owns memory, and this value of it is stored to the static variable 'kept'; its memory comes from the scope's allocator, which may reuse it once the scope closes
// CHECK: arena_escape_scope_errors.k:130:1: note [SC368N]: the allocator scope opens here
