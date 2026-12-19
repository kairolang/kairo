// A by-value parameter whose type is a generic parameter is destroyed before
// the scope closes too, whatever the instance is: a `Mark` (a destructor that
// counts), a `[i32]` that grows in the scope (its block comes from the arena,
// and a destructor after the scope would hand it to the global allocator),
// and an `i32` (nothing to destroy). Function form and a generic class with
// an arena of its own.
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

    pub static fn enter() -> usize {
        var p = current
        current = 1
        return p
    }

    pub static fn leave(previous: usize) {
        current = previous
    }

    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        unsafe {
            return (&gbuf[0] as unsafe *u8, (&gbuf[0] as unsafe *u8) + 65536)
        }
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


interface Grow {
    fn grow(self)
}

extend i32 impl Grow {
    fn grow(self) { }
}

extend [i32] impl Grow {
    fn grow(self) {
        self.push(1)
    }
}

extend Mark impl Grow {
    fn grow(self) { }
}

@allocator(Arenas)
fn <T impl Grow> through(v: T) {
    v.grow()
}

@allocator(Arenas)
fn <T impl Grow> through_count(v: T) -> i32 {
    v.grow()
    return 7
}

@allocator(Arenas)
class <T impl Grow> Sink {
    pub var n: i32 = 0

    fn Sink(self) { }

    fn put(self, v: T) {
        v.grow()
        self.n += 1
    }
}

fn nothing() -> [i32] {
    return []
}

fn check(c: bool, const what: string) {
    if !c {
        println(f"FAIL: {what}")
        __builtin_abort()
    }
}

fn main() -> i32 {
    through(Mark(1))
    check(ended_in_scope == 1, "Mark: the parameter died in the scope")
    check(built == ended, "Mark: destroyed once")

    through(nothing())
    check(
        late == 0 && current == 0,
        "[i32] inferred: the parameter died in the scope",
    )

    through<[i32]>([])
    check(
        late == 0 && current == 0,
        "[i32] written: the parameter died in the scope",
    )

    check(through_count(5) == 7, "i32: the value is the caller's own")

    var s = Sink<Mark>()
    s.put(Mark(2))
    check(
        ended_in_scope == 2 && built == ended,
        "Sink<Mark>: the parameter died in the scope",
    )

    var v = Sink<[i32]>()
    v.put([])
    check(
        late == 0 && current == 0 && v.n == 1,
        "Sink<[i32]>: the parameter died in the scope",
    )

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
