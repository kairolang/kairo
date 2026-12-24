// A by-value parameter of a function with '@allocator' that the body passes on
// ends with that call, before the statement after it: the body reads the
// parameter where the lowering keeps it, so the call takes an object of its
// own from it, as it does from any local. One assigned again after the call
// has ended its old value by then.
import builtin::base::alloc::*
import std::io::println

static buf: [u8; 65536]
static cur: usize       = 0
var    log: string      = ""

class Bump {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        var at = align_up(cur, align)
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
        return realloc_by_copy<Bump>(ptr, o, n, align)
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
            return (&buf[0] as unsafe *u8, (&buf[0] as unsafe *u8) + 65536)
        }
    }
}

/// A move leaves 0, nothing held.
class Own {
    pub var n: i32

    fn Own(self, n: i32) {
        self.n = n
    }

    @move fn Own(self, other: Self) {
        self.n  = other.n
        other.n = 0
    }

    fn op finally(self) {
        if self.n > 0 {
            log.push_string(f" ~{self.n}")
        }
    }
}

/// A move leaves the value behind, and what it left is ended too.
class Buf {
    pub var n: i32

    fn Buf(self, n: i32) {
        self.n = n
    }

    @move fn Buf(self, other: Self) = default

    fn op finally(self) {
        log.push_string(f" ~{self.n}")
    }
}

fn give(b: Own) {
    log.push_string(f" give{b.n}")
}

fn give_buf(b: Buf) {
    log.push_string(f" give{b.n}")
}

fn <T> give_any(b: T) {
    log.push_string(" give")
}

fn after() {
    log.push_string(" after")
}

@allocator(Bump)
fn relay(b: Own) {
    give(b)
    after()
}

@allocator(Bump)
fn <T> relay_any(b: T) {
    give_any<T>(b)
    after()
}

@allocator(Bump)
fn again(b: Own) {
    give(b)
    b = Own(2)
    after()
}

@allocator(Bump)
fn again_buf(b: Buf) {
    give_buf(b)
    b = Buf(2)
    after()
}

class Holder {
    fn Holder(self) { }

    @allocator(Bump)
    fn relay(self, b: Own) {
        give(b)
        after()
    }
}

fn show(const what: string) {
    println(f"{what}:{log}.")
    log.clear()
}

fn main() -> i32 {
    relay(Own(1))
    show("relay")
    relay_any<Own>(Own(1))
    show("any")
    again(Own(1))
    show("again")
    again_buf(Buf(1))
    show("again_buf")
    var h = Holder()
    h.relay(Own(1))
    show("method")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: relay: give1 ~1 after.
// CHECK: any: give ~1 after.
// CHECK: again: give1 ~1 after ~2.
// CHECK: again_buf: give1 ~1 {{.*}}after
// CHECK: method: give1 ~1 after.
