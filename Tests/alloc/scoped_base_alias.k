// A constructor with `@set_scoped_allocator(A)`, its own or its class's, may
// name its base through an alias: the base initializer runs first and the
// scope opens after it, as with the base's own name.
import builtin::base::alloc::*
import inputs::counting_arenas::*
import std::io::println

static opened_in_base: bool = false

class Base {
    pub var x: i32

    fn Base(self, x: i32) {
        opened_in_base = opened_in_base || live > 0 || cur != 0
        self.x         = x
    }

    @move fn Base(self, other: Self) = default
}

class Other {
    pub var z: i32

    fn Other(self, z: i32) {
        opened_in_base = opened_in_base || live > 0 || cur != 0
        self.z         = z
    }

    @move fn Other(self, other: Self) = default
}

type B = Base
type BB = B
type O = Other

static buf:       [u8; 65536]
static used:      usize       = 0
static served_fn: i32         = 0
static live:      i32         = 0

class Scoped {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        var at = align_up(used, align)
        used = at + size
        served_fn += 1
        unsafe {
            return (&buf[0] as unsafe *u8) + at
        }
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { }
    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool {
        return n <= o
    }

    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        return realloc_by_copy<Scoped>(ptr, o, n, align)
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        return Scoped::alloc(size, align)
    }

    pub static fn enter() -> usize {
        live += 1
        return 0
    }

    pub static fn leave(m: usize) {
        live -= 1
    }

    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        unsafe {
            return (&buf[0] as unsafe *u8, (&buf[0] as unsafe *u8) + 65536)
        }
    }
}

fn work(n: i32) -> usize {
    var s = "long enough to leave the small buffer of a string ....................".copy()
    s.push_str(f"{n}")
    return s.size()
}

// the function form, one alias and an alias of it
class One derives Base {
    pub var n: usize

    @set_scoped_allocator(Scoped)
    fn One(self, x: i32) {
        B::Base(self, x)
        check(live == 1, "the scope is open after the base")
        self.n = work(x)
    }

    @move fn One(self, other: Self) = default
}

class Two derives B {
    pub var n: usize

    @set_scoped_allocator(Scoped)
    fn Two(self, x: i32) {
        BB::Base(self, x)
        self.n = work(x)
    }

    @move fn Two(self, other: Self) = default
}

// two bases, only the second through an alias, and a const field
class Both derives Base, Other {
    pub const id: i32
    pub var   n:  usize

    @set_scoped_allocator(Scoped)
    fn Both(self, x: i32) {
        Base::Base(self, x)
        O::Other(self, x + 1)
        self.id = x + 2
        self.n  = work(x)
    }

    @move fn Both(self, other: Self) = default
}

// the class form
@set_scoped_allocator(Arenas)
class Held derives Base {
    pub var text: string

    fn Held(self, x: i32) {
        B::Base(self, x)
        check(cur != 0, "the arena is open after the base")
        self.text.push_str(
            "long enough to leave the small buffer of a string ....................",
        )
    }
}

fn main() -> i32 {
    var s0 = served_fn
    var a  = One(1)
    var b  = Two(2)
    var c  = Both(3)
    check(
        a.x == 1 && b.x == 2 && c.x == 3 && c.z == 4 && c.id == 5,
        "every base is built",
    )

    check(a.n == 71 && b.n == 71 && c.n == 71, "the bodies ran")
    check(
        served_fn >= s0 + 3 && live == 0,
        "each body allocated in its scope, all closed",
    )

    {
        var h = Held(6)
        check(
            h.x == 6 && h.text.size() == 70,
            "the arena class's base is built",
        )
    }

    check(opened == closed, "the arena closed")
    check(!opened_in_base, "no scope was open while a base was built")
    println("ok")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: ok
