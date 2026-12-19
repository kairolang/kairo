// A by-value parameter that grows in the scope of its function is destroyed
// before the scope closes, so its destructor never reads blocks the
// allocator took back: Poison fills a scope's memory when the scope closes.
// The elements own blocks too (strings past the small buffer, a vector of
// vectors), and the parameter is grown by the body, by a callee through a
// pointer, and by assignment, in a function, in a method and in a
// constructor.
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

fn text(n: i32) -> string {
    return f"a text long enough to leave the small buffer, number {n}"
}

fn fill(@inout v: [i32], n: i32) {
    for var i = 0; i < n; ++i {
        v.push(i)
    }
}

@allocator(Poison)
fn ints(v: [i32], n: i32) -> i32 {
    for var i = 0; i < n; ++i {
        v.push(i)
    }

    var sum = 0
    for var i: usize = 0; i < v.size(); ++i {
        sum += v[i]
    }

    return sum
}

@allocator(Poison)
fn strings(v: [string]) -> usize {
    for var i = 0; i < 5; ++i {
        v.push(text(i))
    }

    v[0] += " and more"
    return v[0].size() + v[4].size()
}

@allocator(Poison)
fn nested(v: [[string]]) -> usize {
    v.push([])
    v[0].push(text(1))
    v[0].push(text(2))
    return v[0][1].size()
}

@allocator(Poison)
fn map(m: {i32: string}) -> usize {
    for var i = 0; i < 20; ++i {
        m[i] = text(i)
    }

    return m.size() + m[19].size()
}

// Another way to grow it: a callee that takes a pointer, and a whole new value.
@allocator(Poison)
fn other_ways(x: [i32], y: [i32]) -> i32 {
    fill(&x, 4)
    var made: [i32] = [1, 2, 3]
    y = made
    return x[3] + y[2]
}

class Log {
    pub var n: usize = 0

    @allocator(Poison)
    fn Log(self, v: [string]) {
        v.push(text(1))
        self.n = v[0].size()
    }

    @allocator(Poison)
    fn add(self, v: [string]) -> usize {
        v.push(text(2))
        v.push(text(3))
        self.n += v[1].size()
        return self.n
    }
}

fn check(c: bool, const what: string) {
    if !c {
        println(f"FAIL: {what}")
        __builtin_abort()
    }
}

fn settled(const what: string) {
    check(
        cur == 0 && depth == 0,
        f"{what}: the scope closed and gave its memory back",
    )

    check(late == 0, f"{what}: no block was freed after its scope closed")
}

fn main() -> i32 {
    check(ints([], 10) == 45, "ints")
    settled("ints")
    check(strings([]) == text(0).size() + 9 + text(4).size(), "strings")
    settled("strings")
    check(nested([]) == text(2).size(), "nested")
    settled("nested")
    check(map({}) == 20 + text(19).size(), "map")
    settled("map")
    check(other_ways([], []) == 3 + 3, "other_ways")
    settled("other_ways")
    var l = Log([])
    check(l.n == text(1).size(), "constructor")
    check(l.add([]) == text(1).size() + text(3).size(), "method")
    settled("Log")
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
