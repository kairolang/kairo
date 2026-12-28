// A method that writes an atomic stores its value as `=` does: the address of
// a local dangles in what outlives the local's block, unless the atomic is used
// again before then, and a pointer of an allocator scope outlives the scope.

static buf: [u8; 4096]
static cur: usize      = 0

class Bump {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        var at = (cur + align - 1) / align * align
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
        return Bump::alloc(n, align)
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        return Bump::alloc(size, align)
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

class Node {
    pub var v: i64

    fn Node(self, v: i64) {
        self.v = v
    }
}

struct Slot {
    var p: atomic *i64? = null
}

static top:  atomic *i64?  = null
static kept: atomic *Node? = null

fn by_store() {
    var x: i64 = 1
    top.store(&x)
}

fn by_swap(s: *Slot) {
    var x: i64 = 1
    s->p.swap(&x)
}

fn by_exchange(s: *Slot) {
    var x:    i64   = 1
    var want: *i64? = null
    s->p.compare_exchange(&want, &x)
}

fn by_name(s: *Slot) {
    var x:    i64   = 1
    var want: *i64? = null
    s->p.compare_exchange(desired: &x, expected: &want)
}

fn through_pointer(p: *(atomic *i64?)) {
    var x: i64 = 1
    p->store(&x, MemoryOrder::Release)
}

@allocator(Bump)
fn from_scope() {
    var *n = @create Node(3i64)
    kept.store(n)
}

fn put_back() {
    var x: i64 = 1
    top.store(&x)
    top.store(null)
}

fn same_block() -> bool {
    var x: i64          = 1
    var p: atomic *i64? = null
    p.store(&x)
    return p.load() == null
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error [' --implicit-check-not='warning ['
// CHECK: stored_address.k:63:15: error [SC484E]: a pointer that borrows 'x' is stored to the static variable 'top', but 'x' is destroyed at the end of its block
// CHECK: stored_address.k:68:15: error [SC484E]: a pointer that borrows 'x' is stored through the parameter 's', which outlives 'x', but 'x' is destroyed at the end of its block
// CHECK: stored_address.k:74:34: error [SC484E]: a pointer that borrows 'x' is stored through the parameter 's', which outlives 'x', but 'x' is destroyed at the end of its block
// CHECK: stored_address.k:80:36: error [SC484E]: a pointer that borrows 'x' is stored through the parameter 's', which outlives 'x', but 'x' is destroyed at the end of its block
// CHECK: stored_address.k:85:14: error [SC484E]: a pointer that borrows 'x' is stored through the parameter 'p', which outlives 'x', but 'x' is destroyed at the end of its block
// CHECK: stored_address.k:91:16: warning [SC225W]: a pointer from the allocator scope is stored to the static variable 'kept'
