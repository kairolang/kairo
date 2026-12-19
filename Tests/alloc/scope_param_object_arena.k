// A by-value parameter that grows in a method of a class with an arena of its
// own is destroyed before the method's scope closes. Once it closes, a block
// is no longer routed to the arena, so a destructor that ran after would hand
// the arena's memory to the global allocator. `late` counts the blocks freed
// with no scope open, and `ended_in_scope` the destructors that ran with one.
import builtin::base::alloc::*
import std::io::println

static gbuf:           [u8; 65536]
static gcur:           usize       = 0
static current:        usize       = 0
static late:           i32         = 0
static built:          i32         = 0
static ended:          i32         = 0
static ended_in_scope: i32         = 0

class Arenas {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        var at = align_up(gcur, align)
        gcur = at + size
        unsafe {
            return (&gbuf[0] as unsafe *u8) + at
        }
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        if current == 0 {
            late += 1
        }
    }

    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool {
        return n <= o
    }

    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        return realloc_by_copy<Arenas>(ptr, o, n, align)
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        return Arenas::alloc(size, align)
    }

    pub static fn arena_open() -> usize {
        return 1
    }

    pub static fn arena_close(arena: usize) { }

    pub static fn arena_enter(arena: usize) -> usize {
        var p = current
        current = arena
        return p
    }

    pub static fn arena_leave(previous: usize) {
        current = previous
    }

    pub static fn arena_range(arena: usize) -> (unsafe *u8, unsafe *u8) {
        unsafe {
            return (&gbuf[0] as unsafe *u8, (&gbuf[0] as unsafe *u8) + 65536)
        }
    }
}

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
            if current != 0 {
                ended_in_scope += 1
            }
        }
    }
}

fn text(n: i32) -> string {
    return f"a text long enough to leave the small buffer, number {n}"
}

@allocator(Arenas)
class Log {
    pub var n: usize = 0

    fn Log(self) { }

    fn note(self, m: Mark) {
        self.n += m.id as usize
    }

    fn add(self, v: [i32]) {
        v.push(1)
        self.n += v[0] as usize
    }

    fn add_all(self, v: [string]) {
        v.push(text(1))
        v.push(text(2))
        self.n += v[1].size()
    }
}

fn check(c: bool, const what: string) {
    if !c {
        println(f"FAIL: {what}")
        __builtin_abort()
    }
}

fn main() -> i32 {
    var l = Log()
    l.note(Mark(4))
    check(
        l.n == 4 && ended_in_scope == 1,
        "note: the parameter died in the scope",
    )

    check(built == ended, "note: destroyed once")
    l.add([])
    check(l.n == 5, "add")
    check(late == 0 && current == 0, "add: the parameter died in the scope")
    l.add_all([])
    check(l.n == 5 + text(2).size(), "add_all")
    check(late == 0 && current == 0, "add_all: the elements died in the scope")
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
