// A by-value parameter may grow in a scope that is the whole body of the
// function: it is destroyed before the scope closes, and the blocks it took
// there go back to the allocator that made them, with the scope still open.
// Under Arena, whose free does nothing and whose close takes its memory
// back, and under Slots, whose free hands a slot out again. Each function
// grows its parameter and reads it, so the caller checks the values; the
// counts check that every block came back to its own allocator.
import builtin::base::alloc::*
import std::io::println

static arena_buf:    [u8; 65536]
static arena_cur:    usize       = 0
static arena_open:   i32         = 0
static arena_allocs: i32         = 0
static arena_frees:  i32         = 0
static arena_late:   i32         = 0 // frees with no Arena scope open

static slot_buf:    [u8; 65536]
static slot_next:   usize       = 0
static slot_list:   usize       = 0 // offset + 1 of the first free slot, 0: none
static slot_allocs: i32         = 0
static slot_frees:  i32         = 0

eval SLOT: usize = 1024

fn check(c: bool, const what: string) {
    if !c {
        println(f"FAIL: {what}")
        __builtin_abort()
    }
}

class Arena {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        var at = align_up(arena_cur, align)
        arena_cur = at + size
        arena_allocs += 1
        unsafe {
            return (&arena_buf[0] as unsafe *u8) + at
        }
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        var lo = unsafe (&arena_buf[0] as unsafe *u8) as usize
        if (ptr as usize) < lo || (ptr as usize) >= lo + 65536 {
            __builtin_abort()
        }

        arena_frees += 1
        if arena_open == 0 {
            arena_late += 1
        }
    }

    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool {
        return n <= o
    }

    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        return realloc_by_copy<Arena>(ptr, o, n, align)
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        return Arena::alloc(size, align)
    }

    pub static fn enter() -> usize {
        arena_open += 1
        return arena_cur
    }

    pub static fn leave(m: usize) {
        arena_open -= 1
        arena_cur = m
    }

    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        unsafe {
            return (&arena_buf[0] as unsafe *u8, (&arena_buf[0] as unsafe *u8) + 65536)
        }
    }
}

class Slots {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        if size > SLOT {
            __builtin_abort()
        }

        slot_allocs += 1
        var at = slot_next
        unsafe {
            if slot_list != 0 {
                at        = slot_list - 1
                slot_list = *(((&slot_buf[0] as unsafe *u8) + at) as unsafe *usize)
            } else {
                slot_next = at + SLOT
            }

            return (&slot_buf[0] as unsafe *u8) + at
        }
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        var lo = unsafe (&slot_buf[0] as unsafe *u8) as usize
        if (ptr as usize) < lo || (ptr as usize) >= lo + 65536 {
            __builtin_abort()
        }

        slot_frees += 1
        unsafe {
            *(ptr as unsafe *usize) = slot_list
        }

        slot_list = (ptr as usize) - lo + 1
    }

    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool {
        return n <= SLOT
    }

    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
        return realloc_by_copy<Slots>(ptr, o, n, align)
    }

    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 {
        return Slots::alloc(size, align)
    }

    pub static fn enter() -> usize {
        return 0
    }

    pub static fn leave(m: usize) { }
    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        unsafe {
            return (&slot_buf[0] as unsafe *u8, (&slot_buf[0] as unsafe *u8) + 65536)
        }
    }
}

struct Bag {
    pub var name:  string
    pub var items: [i32]
}

fn text(n: i32) -> string {
    return f"a text long enough to leave the small buffer, number {n}"
}

fn fill(@inout v: [i32], n: i32) {
    for var i = 0; i < n; ++i {
        v.push(i)
    }
}

@allocator(Arena)
fn ints(v: [i32], n: i32) -> i32 {
    var before = v.size() as i32
    for var i = 0; i < n; ++i {
        v.push(i)
    }

    var sum = 0
    for var i: usize = 0; i < v.size(); ++i {
        sum += v[i]
    }

    return sum * 100 + before
}

// The elements own blocks too: dropping the parameter reads them.
@allocator(Arena)
fn strings(v: [string]) -> usize {
    for var i = 0; i < 5; ++i {
        v.push(text(i))
    }

    v[0] += " and more"
    return v[0].size() + v[4].size()
}

@allocator(Arena)
fn map(m: {i32: string}) -> usize {
    for var i = 0; i < 20; ++i {
        m[i] = text(i)
    }

    return m.size() + m[19].size()
}

// A part of the parameter, one assigned whole, one grown through a pointer
// and one by a callee.
@allocator(Arena)
fn parts(b: Bag, w: [i32], x: [i32], y: [i32], z: [[i32]]) -> i32 {
    b.name.push_string(text(1))
    b.items.push(7)
    var made: [i32] = [1, 2, 3]
    w = made
    var *p = &x
    p->push(4)
    fill(&y, 3)
    z.push([])
    z[0].push(8)
    return b.items[0] + w[2] + x[0] + y[2] + z[0][0] + (b.name.size() as i32) * 100
}

@allocator(Slots)
fn in_slots(v: [string]) -> usize {
    v.push(text(1))
    v.push(text(2))
    return v[1].size()
}

// Nested: the inner scope is the one the parameter grows in.
@allocator(Slots)
@allocator(Arena)
fn two(v: [i32]) -> i32 {
    v.push(5)
    return v[0]
}

// Called from another scope: the inner function's blocks go to its own
// allocator, with the outer scope still open.
@allocator(Slots)
fn outer() -> i32 {
    var mine: [i32] = [1, 2]
    var r           = ints([], 10)
    mine.push(r)
    return mine[2]
}

class Adder {
    pub var sum: i32 = 0

    @allocator(Arena)
    fn Adder(self, v: [i32]) {
        v.push(3)
        self.sum = v[0]
    }

    @allocator(Arena)
    fn add(self, v: [i32]) -> i32 {
        v.push(4)
        self.sum += v[0]
        return self.sum
    }
}

fn settled(const what: string) {
    check(arena_allocs == arena_frees, f"{what}: every Arena block came back")
    check(slot_allocs == slot_frees, f"{what}: every Slots block came back")
    check(arena_cur == 0 && arena_open == 0, f"{what}: Arena is empty")
}

fn main() -> i32 {
    check(ints([], 10) == 4500, "an empty vector")
    check(arena_late == 0, "every block was freed with the scope open")
    settled("ints")

    // A value built outside keeps its own allocator when it grows.
    var used = arena_allocs
    check(ints([10, 20, 30], 40) == 84003, "a vector with a global block")
    check(arena_allocs == used, "its growth stayed with the global heap")

    // Two calls in one expression: the first parameter is gone before the
    // second scope uses the same memory.
    check(ints([], 3) + ints([], 100) == 300 + 495000, "two calls")
    check(strings([]) + strings([]) == 2 * (2 * text(1).size() + 9), "strings")
    settled("strings")
    check(map({}) == 20 + text(19).size(), "a map")
    settled("map")
    check(
        parts(Bag(), [], [], [], []) == 7 + 3 + 4 + 2 + 8 + (text(1).size() as i32) * 100,
        "parts",
    )

    settled("parts")

    for var i = 0; i < 200; ++i {
        check(in_slots([]) == text(2).size(), "a slot allocator")
    }

    check(slot_allocs > 200, "the parameter grew in Slots")
    settled("in_slots")
    check(two([]) == 5, "two scopes")
    settled("two")
    check(outer() == 4500, "a scope inside another")
    settled("outer")
    var a = Adder([])
    check(a.add([]) == 7 && a.sum == 7, "a constructor and a method")
    settled("Adder")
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
