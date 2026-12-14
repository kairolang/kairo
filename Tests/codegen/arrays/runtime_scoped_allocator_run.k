// XFAIL: *
// A runtime array that does not fit the stack draws its block from the
// scoped allocator in effect, through the same raw allocation every other
// allocation uses, and gives it back when the array's scope ends, inside
// the allocator's scope. Waits on the heap path calling the builtin raw
// allocation entry points, which the builtin root does not export yet; the
// heap path takes the global allocator today, so the counts stay 0.

import builtin::base::alloc::*
import std::io

// A bump arena that counts what reaches it.
static arena:  [u8; 2097152]
static cursor: usize = 0
static allocs: i32   = 0
static frees:  i32   = 0

fn bump(size: usize, align: usize) -> unsafe *u8 {
    var at = align_up(cursor, align)
    cursor = at + size
    allocs += 1
    unsafe { return (&arena[0] as unsafe *u8) + at }
}

class Counting {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 { return bump(size, align) }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { frees += 1 }
    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return false }
    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 { return bump(n, align) }
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return bump(size, align) }
    pub static fn enter() -> usize { return cursor }
    pub static fn leave(m: usize) { cursor = m }
    pub static fn range() -> (unsafe *u8, unsafe *u8) {
        unsafe { return (&arena[0] as unsafe *u8, (&arena[0] as unsafe *u8) + 2097152) }
    }
}

@no_inline
fn total(n: usize) -> usize {
    var a: [u8; n]
    return a.size()
}

fn main() -> i32 {
    var t: usize = 0
    @set_scoped_allocator(Counting) {
        t = total(1 << 20)
    }

    io::println(f"{t} {allocs} {frees}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 1048576 1 1
