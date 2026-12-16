// A pointer from an allocator scope stored to an `@inout` parameter is
// SC225W: the parameter is the caller's variable, which outlives the
// scope. Stored to a by-value parameter it replaces the function's own
// copy only, which nothing reads after the call.

static buf: [u8; 4096]
static cur: usize = 0
class Bump {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 { var at = (cur + align - 1) / align * align; cur = at + size; unsafe { return (&buf[0] as unsafe *u8) + at } }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { }
    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return n <= o }
    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 { return Bump::alloc(n, align) }
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return Bump::alloc(size, align) }
    pub static fn enter() -> usize { return cur }
    pub static fn leave(m: usize) { cur = m }
    pub static fn range() -> (unsafe *u8, unsafe *u8) { unsafe { return (&buf[0] as unsafe *u8, (&buf[0] as unsafe *u8) + 4096) } }
}

class Node {
    pub var v: i64
    fn Node(self, v: i64) { self.v = v }
}

fn to_caller(@inout out: *Node?) {
    @set_scoped_allocator(Bump) {
        var *n = @create Node(1i64)
        out = n
    }
}

fn to_own_copy(out: *Node?) -> bool {
    @set_scoped_allocator(Bump) {
        var *n = @create Node(2i64)
        out = n
    }

    return out == &null
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: scope_escape_inout_param.k:27:15: warning [SC225W]: a pointer from the allocator scope is stored to the parameter 'out', which outlives the scope; it dangles once the scope closes
// CHECK-NEXT: scope_escape_inout_param.k:25:5: note [I900N]: the scope is opened here; it closes at the end of this block, and its allocator may then reuse the memory of everything allocated in it
