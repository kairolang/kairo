// What an allocator scope leaves alone: a const call on an outer value, a
// local declared inside the scope, a container made inside it, an outer
// value changed before the scope opens and after it closes, a closure that
// copies an outer value, an arena object's own method, and a value with no
// memory of its own, a generator made outside the scope and resumed in
// it. And a class's field changed from outside its methods
// where the scope serves the allocator the class declares and the object
// dies inside the scope: a local of the scope, and `self` of another class
// with the same allocator, whose arena is the scope.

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

@set_scoped_allocator(Dual)
class Note {
    pub var text: string
}

@set_scoped_allocator(Dual)
class Log {
    pub var items: [i32]
    pub var names: [string]
    pub var inner: Note

    fn add(self, x: i32) {
        self.items.push(x)
    }

    fn inner_grows(self) {
        self.inner.text.push_str("the same allocator ......................")
    }
}

fn const_call(const v: [i32]) -> usize {
    var outer: [i32] = [1, 2]
    @set_scoped_allocator(Dual) {
        var n = outer.size() + v.size()
        return n
    }
}

@set_scoped_allocator(Dual)
fn inside() -> usize {
    var mine: [i32] = []
    mine.push(1)
    var built: [i32] = [1, 2, 3]
    built.push(4)
    var text = "abc".copy()
    text.push_str("def")
    return mine.size() + built.size() + text.size()
}

fn before_and_after() -> i32 {
    var v: [i32] = []
    v.push(1)
    @set_scoped_allocator(Dual) {
        var n = v.size()
    }
    v.push(2)
    return v[1]
}

fn copied_into_closure() {
    var v: [i32] = []
    @set_scoped_allocator(Dual) {
        var f = fn ()|v| { v.push(1) }
        f()
    }
}

fn arena_object_method() {
    var l = Log()
    @set_scoped_allocator(Dual) {
        l.add(1)
    }
}

fn plain_counter() -> i32 {
    var n = 0
    @set_scoped_allocator(Dual) {
        n += 1
        return n
    }
}

@set_scoped_allocator(Dual)
fn folded() -> usize {
    var l = Log()
    l.items.push(1)
    l.names[0] = "a name ..............................................".copy()
    return l.items.size()
}

fn counter() -> yield i32 {
    yield 1
    yield 2
}

fn resumed_inside() -> i32 {
    var g = counter()
    @set_scoped_allocator(Dual) {
        var n = 0
        while g.resume() {
            n += *g.current()
        }
        return n
    }
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error [" --implicit-check-not="warning [SC2"
