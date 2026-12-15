import builtin::base::alloc::*
import std::io::println
static arenas: [u8; 262144]
static cursor: [usize; 64]
static level: usize = 0
static frees: [i32; 64]
fn base(k: usize) -> unsafe *u8 { unsafe { return (&arenas[0] as unsafe *u8) + k * 4096 } }
fn level_of(p: unsafe *u8) -> usize { return ((p as usize) - (base(0) as usize)) / 4096 }
class Bump {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        var k = level - 1
        var at = align_up(cursor[k], align)
        cursor[k] = at + size
        return base(k) + at
    }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { frees[level_of(ptr)] += 1 }
    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return n <= o }
    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 { return realloc_by_copy<Bump>(ptr, o, n, align) }
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return Bump::alloc(size, align) }
    pub static fn enter() -> usize { return cursor[level - 1] }
    pub static fn leave(m: usize) { cursor[level - 1] = m }
    pub static fn range() -> (unsafe *u8, unsafe *u8) { return (base(level - 1), base(level - 1) + 4096) }
}
fn check(c: bool, what: string) { if !c { println(f"FAIL: {what}"); __builtin_abort() } }
static blocks: [usize; 64]
fn open_scope() -> __builtin_set_scoped_allocator<Bump> { level += 1; return __builtin_set_scoped_allocator<Bump>() }
fn nest(d: usize, max: usize, g: unsafe *u8) {
    if d == max {
        // innermost: free a block from every level, newest to oldest and back
        for var k: usize = 0; k < max; k += 1 {
            unsafe { @free(size: 16, align: 8) (blocks[k] as unsafe *u8) }
        }
        @free(size: 32, align: 8) g    // global block, deep inside
        return
    }
    nest_in(d, max, g)
    level -= 1                // after the scope's destructor has left its own level
}
fn nest_in(d: usize, max: usize, g: unsafe *u8) {
    var s = open_scope()      // moved out of open_scope
    var unsafe *p = @alloc(size: 16, align: 8)
    check(level_of(p) == d, "alloc goes to the top scope")
    unsafe { blocks[d] = p as usize }
    nest(d + 1, max, g)
}
fn main() -> i32 {
    for var max: usize = 1; max <= 40; max += 13 {
        for var k = 0; k < 64; k += 1 { frees[k] = 0; cursor[k] = 0 }
        var unsafe *g = @alloc(size: 32, align: 8, in: System)
        nest(0, max, g)
        for var k: usize = 0; k < max; k += 1 { check(frees[k] == 1, "each level freed once, to its own scope") }
        // after closing everything, global again
        var unsafe *h = @alloc(size: 16, align: 8)
        check(level_of(h) >= 64, "global after all scopes close")
        @free(size: 16, align: 8) h
    }
    // reopen deep a second time: chunks are reused
    nest(0, 40, @alloc(size: 32, align: 8, in: System))
    println("ok")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// The scope stack past its first chunk (16 frames): 1, 14, 27 and 40 scopes
// deep, each opened in a helper and moved out to its caller. At the
// innermost level a block from every level is freed and must reach its own
// scope's free (the packed-range scan below the top frame), and a global
// block freed there must reach Global without a scan (the top frame's
// bounding box). Then 40 deep again, on the chunks kept from the first run.
// The warning for `blocks` is expected: the test keeps scope pointers
// on purpose.
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
