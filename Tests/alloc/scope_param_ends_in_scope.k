// A by-value parameter of a function that opens an allocator scope for its
// body is destroyed before the scope closes: the allocator takes its memory
// back when the scope closes (Poison fills it), so a destructor that ran
// after would read what the allocator already gave up. `ended_in_scope`
// counts the destructors that ran while a scope was open; every object is
// built once and destroyed once, whether the body passes it on, moves it to
// a local, names it in a closure or only reads it.
import builtin::base::alloc::*
import std::io::println

static buf:   [u8; 65536]
static cur:   usize       = 0
static depth: i32         = 0
static late:  i32         = 0 // frees with no scope open

class Poison {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        var at = align_up(cur, align)
        cur = at + size
        unsafe {
            return (&buf[0] as unsafe *u8) + at
        }
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        if depth == 0 {
            late += 1
        }
    }

    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool {
        return n <= o
    }

    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        return realloc_by_copy<Poison>(ptr, o, n, align)
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        return Poison::alloc(size, align)
    }

    pub static fn enter() -> usize {
        depth += 1
        return cur
    }

    pub static fn leave(m: usize) {
        depth -= 1
        for var i = m; i < cur; ++i {
            buf[i] = 0xDD
        }

        cur = m
    }

    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        unsafe {
            return (&buf[0] as unsafe *u8, (&buf[0] as unsafe *u8) + 65536)
        }
    }
}

static built:          i32 = 0
static ended:          i32 = 0
static ended_in_scope: i32 = 0

// A MOVE value: a moved-from object is not live and counts nothing.
class Mark {
    var id:   i32  = 0
    var live: bool = false

    fn Mark(self, id: i32) {
        self.id   = id
        self.live = true
        built += 1
    }

    @move fn Mark(self, other: Self) {
        self.id    = other.id
        self.live  = other.live
        other.live = false
    }

    fn op finally(self) {
        if self.live {
            ended += 1
            if depth > 0 {
                ended_in_scope += 1
            }
        }
    }
}

fn consume(m: Mark) { }

@allocator(Poison)
fn plain(m: Mark) -> i32 {
    return m.id
}

// The body moves it to a local of its own.
@allocator(Poison)
fn keep(m: Mark) -> i32 {
    var other = m
    return other.id
}

// The body hands it to another function, which destroys it.
@allocator(Poison)
fn relay(m: Mark) {
    consume(m)
}

// Two parameters, and a parameter the body does not name.
@allocator(Poison)
fn pair(a: Mark, b: Mark, c: Mark) -> i32 {
    return a.id + b.id
}

// A `const` parameter cannot grow, and an `@inout` one is the caller's: the
// function ends neither.
@allocator(Poison)
fn borrowed(const a: Mark, @inout b: Mark) -> i32 {
    return a.id + b.id
}

class Holder {
    pub var sum: i32 = 0

    @allocator(Poison)
    fn take(self, m: Mark) -> i32 {
        self.sum += m.id
        return self.sum
    }

    @allocator(Poison)
    fn Holder(self, m: Mark) {
        self.sum = m.id
    }
}

fn check(c: bool, const what: string) {
    if !c {
        println(f"FAIL: {what}")
        __builtin_abort()
    }
}

fn settled(const what: string) {
    check(built == ended, f"{what}: every object destroyed once")
    check(depth == 0, f"{what}: no scope left open")
    check(late == 0, f"{what}: no free after a scope closed")
}

fn tail() {
    var b = Mark(8)
    check(borrowed(Mark(7), &b) == 15, "borrowed")
    check(
        ended_in_scope == 6 && ended == built - 1,
        "borrowed: the caller's objects stay",
    )

    var h = Holder(Mark(9))
    check(ended_in_scope == 7, "a constructor")
    check(h.take(Mark(10)) == 19, "a method")
    check(ended_in_scope == 8, "a method")
}

fn main() -> i32 {
    check(plain(Mark(1)) == 1, "plain")
    check(ended_in_scope == 1, "plain: the parameter died in the scope")
    settled("plain")

    check(keep(Mark(2)) == 2, "keep")
    check(ended_in_scope == 2, "keep: the local died in the scope")
    settled("keep")

    relay(Mark(3))
    check(ended_in_scope == 3, "relay")
    settled("relay")

    check(pair(Mark(4), Mark(5), Mark(6)) == 9, "pair")
    check(ended_in_scope == 6, "pair: three parameters died in the scope")
    settled("pair")

    tail()
    settled("tail")
    println("ok")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.o2 %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe --cache-dir %t.o2
// RUN: %t.exe | %FileCheck %s
// CHECK: ok
